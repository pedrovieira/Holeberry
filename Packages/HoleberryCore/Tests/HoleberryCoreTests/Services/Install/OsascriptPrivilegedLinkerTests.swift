import Foundation
import HoleberryCoreTestSupport
import Testing

@testable import HoleberryCore

enum LinkOperation: CaseIterable, Sendable {
  case create
  case remove

  var scriptText: String {
    switch self {
    case .create:
      OsascriptPrivilegedLinker.createScript
    case .remove:
      OsascriptPrivilegedLinker.removeScript
    }
  }
}

enum ForeignShellItem: CaseIterable, Sendable {
  case file
  case folder
  case foreignLink
}

@Suite("Osascript privileged linker")
struct OsascriptPrivilegedLinkerTests {
  private let fileManager = FileManager.default

  @Test("Create script creates a missing parent folder and the link")
  func createScriptCreatesMissingParentFolderAndLink() throws {
    let root = try makeRoot()
    defer { removeRoot(root) }
    let location = root.appendingPathComponent("missing/parents/bin/holeberry")
    let target = root.appendingPathComponent("Holeberry.app/Contents/Helpers/holeberry")
    try fileManager.createDirectory(
      at: target.deletingLastPathComponent(),
      withIntermediateDirectories: true
    )
    fileManager.createFile(atPath: target.path, contents: Data())

    let result = try runShell(
      OsascriptPrivilegedLinker.createScript,
      location: location.path,
      target: target.path,
      suffix: ".app/Contents/Helpers/holeberry"
    )

    #expect(result.status == 0)
    #expect(result.errorText.isEmpty)
    let destination = try fileManager.destinationOfSymbolicLink(atPath: location.path)
    #expect(destination == target.path)
  }

  @Test("Create script replaces an owned link")
  func createScriptReplacesOwnedLink() throws {
    let root = try makeRoot()
    defer { removeRoot(root) }
    let location = root.appendingPathComponent("bin/holeberry")
    try fileManager.createDirectory(
      at: location.deletingLastPathComponent(),
      withIntermediateDirectories: true
    )
    let oldTarget = root.appendingPathComponent("Old.app/Contents/Helpers/holeberry")
    try fileManager.createSymbolicLink(atPath: location.path, withDestinationPath: oldTarget.path)
    let target = root.appendingPathComponent("New.app/Contents/Helpers/holeberry")

    let result = try runShell(
      OsascriptPrivilegedLinker.createScript,
      location: location.path,
      target: target.path,
      suffix: ".app/Contents/Helpers/holeberry"
    )

    #expect(result.status == 0)
    #expect(result.errorText.isEmpty)
    let destination = try fileManager.destinationOfSymbolicLink(atPath: location.path)
    #expect(destination == target.path)
  }

  @Test("Both scripts leave a file, a folder and a foreign link unchanged")
  func foreignItemsStayUnchanged() throws {
    for kind in ForeignShellItem.allCases {
      for operation in LinkOperation.allCases {
        try assertForeignItemUnchanged(kind: kind, operation: operation)
      }
    }
  }

  @Test("Create script keeps a target path with special characters exact")
  func createScriptKeepsSpecialTargetExact() throws {
    let root = try makeRoot()
    defer { removeRoot(root) }
    let location = root.appendingPathComponent("bin/holeberry")
    let trickyFolder = "Some App's \"quoted\" \\ $(id) `id`"
    let target = root.appendingPathComponent(trickyFolder)
      .appendingPathComponent("Contents/Helpers/holeberry")

    let result = try runShell(
      OsascriptPrivilegedLinker.createScript,
      location: location.path,
      target: target.path,
      suffix: ".app/Contents/Helpers/holeberry"
    )

    #expect(result.status == 0)
    #expect(result.errorText.isEmpty)
    let destination = try fileManager.destinationOfSymbolicLink(atPath: location.path)
    #expect(destination == target.path)
  }

  @Test("Remove script removes an owned link")
  func removeScriptRemovesOwnedLink() throws {
    let root = try makeRoot()
    defer { removeRoot(root) }
    let location = root.appendingPathComponent("bin/holeberry")
    try fileManager.createDirectory(
      at: location.deletingLastPathComponent(),
      withIntermediateDirectories: true
    )
    let target = root.appendingPathComponent("Holeberry.app/Contents/Helpers/holeberry")
    try fileManager.createSymbolicLink(atPath: location.path, withDestinationPath: target.path)

    let result = try runShell(
      OsascriptPrivilegedLinker.removeScript,
      location: location.path,
      target: target.path,
      suffix: ".app/Contents/Helpers/holeberry"
    )

    #expect(result.status == 0)
    #expect(result.errorText.isEmpty)
    #expect((try? fileManager.attributesOfItem(atPath: location.path)) == nil)
  }

  @Test("Remove script exits 0 when nothing is there")
  func removeScriptIgnoresMissingLocation() throws {
    let root = try makeRoot()
    defer { removeRoot(root) }
    let location = root.appendingPathComponent("missing/bin/holeberry")
    let target = root.appendingPathComponent("Holeberry.app/Contents/Helpers/holeberry")

    let result = try runShell(
      OsascriptPrivilegedLinker.removeScript,
      location: location.path,
      target: target.path,
      suffix: ".app/Contents/Helpers/holeberry"
    )

    #expect(result.status == 0)
    #expect(result.errorText.isEmpty)
    #expect((try? fileManager.attributesOfItem(atPath: location.path)) == nil)
  }

  @Test("Create link runs osascript with separate arguments")
  func createLinkRunsOsascriptWithSeparateArguments() async throws {
    let mock = MockCommandRunning()
    let linker = OsascriptPrivilegedLinker(runner: mock)
    let link = makeLink()

    try await linker.createLink(link)

    try assertOsascriptArguments(mock: mock, operation: .create, link: link)
  }

  @Test("Remove link runs osascript with separate arguments")
  func removeLinkRunsOsascriptWithSeparateArguments() async throws {
    let mock = MockCommandRunning()
    let linker = OsascriptPrivilegedLinker(runner: mock)
    let link = makeLink()

    try await linker.removeLink(link)

    try assertOsascriptArguments(mock: mock, operation: .remove, link: link)
  }

  @Test("A cancelled osascript call throws cancelled", arguments: LinkOperation.allCases)
  func cancelledCallThrowsCancelled(operation: LinkOperation) async throws {
    let mock = MockCommandRunning()
    mock.runStub = .success(
      CommandResult(exitCode: 1, errorText: "  execution error: User canceled. (-128)\n")
    )
    let linker = OsascriptPrivilegedLinker(runner: mock)
    let link = makeLink()

    await #expect(throws: ManagedLinkError.cancelled) {
      try await run(operation, linker: linker, link: link)
    }
  }

  @Test("Other osascript error text becomes a failed error", arguments: LinkOperation.allCases)
  func otherErrorBecomesFailed(operation: LinkOperation) async throws {
    let mock = MockCommandRunning()
    mock.runStub = .success(
      CommandResult(exitCode: 1, errorText: "\n Another file exists at /usr/local/bin/holeberry \t\n")
    )
    let linker = OsascriptPrivilegedLinker(runner: mock)
    let link = makeLink()

    await #expect(throws: ManagedLinkError.failed("Another file exists at /usr/local/bin/holeberry")) {
      try await run(operation, linker: linker, link: link)
    }
  }

  @Test("Empty osascript error text uses the exit code", arguments: LinkOperation.allCases)
  func emptyErrorTextUsesExitCode(operation: LinkOperation) async throws {
    let mock = MockCommandRunning()
    mock.runStub = .success(CommandResult(exitCode: 2, errorText: " \n"))
    let linker = OsascriptPrivilegedLinker(runner: mock)
    let link = makeLink()

    await #expect(throws: ManagedLinkError.failed("osascript ended with code 2.")) {
      try await run(operation, linker: linker, link: link)
    }
  }

  @Test("A thrown command error becomes a failed error", arguments: LinkOperation.allCases)
  func thrownCommandErrorBecomesFailed(operation: LinkOperation) async throws {
    let mock = MockCommandRunning()
    mock.runStub = .failure(
      NSError(
        domain: "test",
        code: 1,
        userInfo: [NSLocalizedDescriptionKey: "Could not start osascript"]
      )
    )
    let linker = OsascriptPrivilegedLinker(runner: mock)
    let link = makeLink()

    await #expect(throws: ManagedLinkError.failed("Could not start osascript")) {
      try await run(operation, linker: linker, link: link)
    }
  }

  @Test("Successful osascript calls return without error", arguments: LinkOperation.allCases)
  func successfulCallsReturn(operation: LinkOperation) async throws {
    let mock = MockCommandRunning()
    let linker = OsascriptPrivilegedLinker(runner: mock)
    let link = makeLink()

    try await run(operation, linker: linker, link: link)

    #expect(mock.runCallCount == 1)
  }

  private static let expectedAppleScript =
    "on run argv\n"
    + "  do shell script \"/bin/sh -c \" & quoted form of (item 1 of argv)"
    + " & \" sh \" & quoted form of (item 2 of argv)"
    + " & \" \" & quoted form of (item 3 of argv)"
    + " & \" \" & quoted form of (item 4 of argv)"
    + " with prompt (item 5 of argv) with administrator privileges\n"
    + "end run"

  private func assertOsascriptArguments(
    mock: MockCommandRunning,
    operation: LinkOperation,
    link: ManagedLink
  ) throws {
    #expect(mock.runCallCount == 1)
    #expect(mock.runLastArgs?.executable == URL(fileURLWithPath: "/usr/bin/osascript"))
    let arguments = try #require(mock.runLastArgs?.arguments)
    #expect(arguments.count == 7)
    #expect(arguments[0] == "-e")
    #expect(arguments[1] == Self.expectedAppleScript)
    #expect(arguments[2] == operation.scriptText)
    #expect(arguments[3] == link.location.path)
    #expect(arguments[4] == link.target.path)
    #expect(arguments[5] == link.ownedSuffix)
    #expect(arguments[6] == "Holeberry wants to change the holeberry command in /usr/local/bin.")
    #expect(!arguments[1].contains(link.location.path))
    #expect(!arguments[1].contains(link.target.path))
    #expect(!arguments[1].contains(link.ownedSuffix))
    #expect(!arguments[1].contains(arguments[6]))
  }

  private func run(
    _ operation: LinkOperation,
    linker: OsascriptPrivilegedLinker,
    link: ManagedLink
  ) async throws(ManagedLinkError) {
    switch operation {
    case .create:
      try await linker.createLink(link)
    case .remove:
      try await linker.removeLink(link)
    }
  }

  private func assertForeignItemUnchanged(
    kind: ForeignShellItem,
    operation: LinkOperation
  ) throws {
    let root = try makeRoot()
    defer { removeRoot(root) }
    let location = root.appendingPathComponent("bin/holeberry")
    try fileManager.createDirectory(
      at: location.deletingLastPathComponent(),
      withIntermediateDirectories: true
    )
    let originalData = Data("keep".utf8)
    switch kind {
    case .file:
      fileManager.createFile(atPath: location.path, contents: originalData)
    case .folder:
      try fileManager.createDirectory(at: location, withIntermediateDirectories: false)
    case .foreignLink:
      try fileManager.createSymbolicLink(atPath: location.path, withDestinationPath: "/usr/bin/true")
    }
    let target = root.appendingPathComponent("Holeberry.app/Contents/Helpers/holeberry")

    let result = try runShell(
      operation.scriptText,
      location: location.path,
      target: target.path,
      suffix: ".app/Contents/Helpers/holeberry"
    )

    #expect(result.status == 1)
    #expect(
      result.errorText.trimmingCharacters(in: .whitespacesAndNewlines)
        == "Another file exists at \(location.path)"
    )
    switch kind {
    case .file:
      #expect(fileManager.contents(atPath: location.path) == originalData)
    case .folder:
      let attributes = try fileManager.attributesOfItem(atPath: location.path)
      #expect(attributes[.type] as? FileAttributeType == .typeDirectory)
    case .foreignLink:
      let destination = try fileManager.destinationOfSymbolicLink(atPath: location.path)
      #expect(destination == "/usr/bin/true")
    }
  }

  private func makeLink() -> ManagedLink {
    ManagedLink(
      location: URL(fileURLWithPath: "/usr/local/bin/holeberry"),
      target: URL(fileURLWithPath: "/Applications/Holeberry.app/Contents/Helpers/holeberry"),
      ownedSuffix: ".app/Contents/Helpers/holeberry"
    )
  }

  private func runShell(
    _ script: String,
    location: String,
    target: String,
    suffix: String
  ) throws -> (status: Int32, errorText: String) {
    let process = Process()
    process.executableURL = URL(fileURLWithPath: "/bin/sh")
    process.arguments = ["-c", script, "sh", location, target, suffix]
    process.standardOutput = FileHandle.nullDevice
    let errorPipe = Pipe()
    process.standardError = errorPipe
    try process.run()
    let errorData = errorPipe.fileHandleForReading.readDataToEndOfFile()
    process.waitUntilExit()
    return (process.terminationStatus, String(bytes: errorData, encoding: .utf8) ?? "")
  }

  private func makeRoot() throws -> URL {
    let root = fileManager.temporaryDirectory
      .appendingPathComponent("HoleberryPrivilegedLinker-\(UUID().uuidString)", isDirectory: true)
    try fileManager.createDirectory(at: root, withIntermediateDirectories: true)
    return root
  }

  private func removeRoot(_ root: URL) {
    try? fileManager.removeItem(at: root)
  }
}

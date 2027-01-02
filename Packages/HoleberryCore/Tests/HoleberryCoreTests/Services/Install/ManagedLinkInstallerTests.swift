import Foundation
import HoleberryCoreTestSupport
import Testing

@testable import HoleberryCore

enum ConflictKind: CaseIterable, Sendable {
  case file
  case folder
  case foreignLink
}

enum OwnedLinkDestination: CaseIterable, Sendable {
  case anotherApp
  case missingApp
}

@Suite("Managed link installer")
struct ManagedLinkInstallerTests {
  private let fileManager = FileManager.default

  @Test("Nothing at the locations gives not installed")
  func nothingThereIsNotInstalled() throws {
    let root = try makeRoot()
    defer { removeRoot(root) }
    let app = try makeApp(in: root)
    let home = try makeHome(in: root)
    let installer = ManagedLinkInstaller.agentSkill(bundleURL: app, home: home)

    #expect(installer.state() == .notInstalled)
  }

  @Test("Install creates missing parent folders and the link")
  func installCreatesMissingParentFolders() async throws {
    let root = try makeRoot()
    defer { removeRoot(root) }
    let app = try makeApp(in: root)
    let home = try makeHome(in: root)
    let installer = ManagedLinkInstaller.agentSkill(bundleURL: app, home: home)
    let location = home.appendingPathComponent(".agents/skills/holeberry")
    let target = app.appendingPathComponent("Contents/Resources/Skills/holeberry")

    try await installer.install()

    #expect(installer.state() == .installed)
    let destination = try fileManager.destinationOfSymbolicLink(atPath: location.path)
    #expect(destination == target.path)
  }

  @Test(
    "A foreign item at the location is a conflict and stays unchanged",
    arguments: ConflictKind.allCases
  )
  func foreignItemIsConflict(kind: ConflictKind) async throws {
    let root = try makeRoot()
    defer { removeRoot(root) }
    let app = try makeApp(in: root)
    let target = app.appendingPathComponent("Contents/Resources/Skills/holeberry")
    let location = root.appendingPathComponent("home/.agents/skills/holeberry")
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
    let link = makeLink(location: location, target: target)
    let installer = makeInstaller(bundleURL: app, links: [link])
    let conflict = ManagedLinkError.conflict(path: location.path)

    #expect(installer.state() == .conflict(path: location.path))
    await #expect(throws: conflict) {
      try await installer.install()
    }
    await #expect(throws: conflict) {
      try await installer.remove()
    }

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

  @Test(
    "An owned link to another or missing app is not installed and install replaces it",
    arguments: OwnedLinkDestination.allCases
  )
  func ownedLinkIsReplaced(destination: OwnedLinkDestination) async throws {
    let root = try makeRoot()
    defer { removeRoot(root) }
    let app = try makeApp(in: root)
    let home = try makeHome(in: root)
    let target = app.appendingPathComponent("Contents/Resources/Skills/holeberry")
    let location = home.appendingPathComponent(".agents/skills/holeberry")
    try fileManager.createDirectory(
      at: location.deletingLastPathComponent(),
      withIntermediateDirectories: true
    )
    let oldDestination: URL
    switch destination {
    case .anotherApp:
      let other = root.appendingPathComponent("Other.app/Contents/Resources/Skills/holeberry")
      try fileManager.createDirectory(at: other, withIntermediateDirectories: true)
      oldDestination = other
    case .missingApp:
      oldDestination = root.appendingPathComponent("Missing.app/Contents/Resources/Skills/holeberry")
    }
    try fileManager.createSymbolicLink(atPath: location.path, withDestinationPath: oldDestination.path)
    let installer = ManagedLinkInstaller.agentSkill(bundleURL: app, home: home)

    #expect(installer.state() == .notInstalled)

    try await installer.install()

    #expect(installer.state() == .installed)
    let installedDestination = try fileManager.destinationOfSymbolicLink(atPath: location.path)
    #expect(installedDestination == target.path)
  }

  @Test("Two links with one installed reports not installed and install adds the other")
  func installAddsMissingLink() async throws {
    let root = try makeRoot()
    defer { removeRoot(root) }
    let app = try makeApp(in: root)
    let target = app.appendingPathComponent("Contents/Resources/Skills/holeberry")
    let firstLocation = root.appendingPathComponent("one/holeberry")
    let secondLocation = root.appendingPathComponent("two/holeberry")
    try fileManager.createDirectory(
      at: firstLocation.deletingLastPathComponent(),
      withIntermediateDirectories: true
    )
    try fileManager.createSymbolicLink(atPath: firstLocation.path, withDestinationPath: target.path)
    let first = makeLink(location: firstLocation, target: target)
    let second = makeLink(location: secondLocation, target: target)
    let installer = makeInstaller(bundleURL: app, links: [first, second])

    #expect(installer.state() == .notInstalled)

    try await installer.install()

    #expect(installer.state() == .installed)
    let firstDestination = try fileManager.destinationOfSymbolicLink(atPath: firstLocation.path)
    let secondDestination = try fileManager.destinationOfSymbolicLink(atPath: secondLocation.path)
    #expect(firstDestination == target.path)
    #expect(secondDestination == target.path)
  }

  @Test("Two links with a conflict on the second install nothing")
  func conflictOnSecondLinkInstallsNothing() async throws {
    let root = try makeRoot()
    defer { removeRoot(root) }
    let app = try makeApp(in: root)
    let target = app.appendingPathComponent("Contents/Resources/Skills/holeberry")
    let firstLocation = root.appendingPathComponent("one/holeberry")
    let secondLocation = root.appendingPathComponent("two/holeberry")
    try fileManager.createDirectory(
      at: secondLocation.deletingLastPathComponent(),
      withIntermediateDirectories: true
    )
    let foreignData = Data("foreign".utf8)
    fileManager.createFile(atPath: secondLocation.path, contents: foreignData)
    let first = makeLink(location: firstLocation, target: target)
    let second = makeLink(location: secondLocation, target: target)
    let installer = makeInstaller(bundleURL: app, links: [first, second])

    await #expect(throws: ManagedLinkError.conflict(path: secondLocation.path)) {
      try await installer.install()
    }

    #expect((try? fileManager.attributesOfItem(atPath: firstLocation.path)) == nil)
    #expect(fileManager.contents(atPath: secondLocation.path) == foreignData)
  }

  @Test("A shared skills folder works for install and remove")
  func sharedSkillsFolder() async throws {
    let root = try makeRoot()
    defer { removeRoot(root) }
    let app = try makeApp(in: root)
    let home = try makeHome(in: root)
    let agentsSkills = home.appendingPathComponent(".agents/skills", isDirectory: true)
    let claude = home.appendingPathComponent(".claude", isDirectory: true)
    try fileManager.createDirectory(at: agentsSkills, withIntermediateDirectories: true)
    try fileManager.createDirectory(at: claude, withIntermediateDirectories: true)
    let sharedSkills = claude.appendingPathComponent("skills")
    try fileManager.createSymbolicLink(atPath: sharedSkills.path, withDestinationPath: agentsSkills.path)
    let installer = ManagedLinkInstaller.agentSkill(bundleURL: app, home: home)

    try await installer.install()

    #expect(installer.state() == .installed)
    let linkLocation = agentsSkills.appendingPathComponent("holeberry")
    let target = app.appendingPathComponent("Contents/Resources/Skills/holeberry")
    let installedDestination = try fileManager.destinationOfSymbolicLink(atPath: linkLocation.path)
    #expect(installedDestination == target.path)

    try await installer.remove()

    #expect(installer.state() == .notInstalled)
    #expect((try? fileManager.attributesOfItem(atPath: linkLocation.path)) == nil)
    let sharedDestination = try fileManager.destinationOfSymbolicLink(atPath: sharedSkills.path)
    #expect(sharedDestination == agentsSkills.path)
    #expect(fileManager.fileExists(atPath: target.path))
  }

  @Test("Creating .claude after install changes the state to not installed")
  func creatingClaudeAfterInstallRequiresAnotherLink() async throws {
    let root = try makeRoot()
    defer { removeRoot(root) }
    let app = try makeApp(in: root)
    let home = try makeHome(in: root)
    let installer = ManagedLinkInstaller.agentSkill(bundleURL: app, home: home)

    try await installer.install()
    #expect(installer.state() == .installed)

    try fileManager.createDirectory(
      at: home.appendingPathComponent(".claude"),
      withIntermediateDirectories: true
    )

    #expect(installer.state() == .notInstalled)
  }

  @Test("Install does not create .claude when it is absent")
  func installDoesNotCreateClaude() async throws {
    let root = try makeRoot()
    defer { removeRoot(root) }
    let app = try makeApp(in: root)
    let home = try makeHome(in: root)
    let installer = ManagedLinkInstaller.agentSkill(bundleURL: app, home: home)

    try await installer.install()

    #expect(installer.state() == .installed)
    #expect(!fileManager.fileExists(atPath: home.appendingPathComponent(".claude").path))
  }

  @Test("Remove deletes the link and leaves the app targets")
  func removeLeavesTargets() async throws {
    let root = try makeRoot()
    defer { removeRoot(root) }
    let app = try makeApp(in: root)
    let home = try makeHome(in: root)
    let installer = ManagedLinkInstaller.agentSkill(bundleURL: app, home: home)
    let location = home.appendingPathComponent(".agents/skills/holeberry")

    try await installer.install()
    try await installer.remove()

    #expect(installer.state() == .notInstalled)
    #expect((try? fileManager.attributesOfItem(atPath: location.path)) == nil)
    let helper = app.appendingPathComponent("Contents/Helpers/holeberry")
    let skill = app.appendingPathComponent("Contents/Resources/Skills/holeberry")
    #expect(fileManager.fileExists(atPath: helper.path))
    #expect(fileManager.fileExists(atPath: skill.path))
  }

  @Test(
    "Install refuses a disk image or translocated app",
    arguments: [
      "/Volumes/Test/Holeberry.app",
      "/private/var/folders/xx/AppTranslocation/1234/d/Holeberry.app"
    ]
  )
  func installRefusesBlockedBundleLocation(path: String) async throws {
    let root = try makeRoot()
    defer { removeRoot(root) }
    let home = try makeHome(in: root)
    let installer = ManagedLinkInstaller.agentSkill(
      bundleURL: URL(fileURLWithPath: path),
      home: home
    )

    await #expect(throws: ManagedLinkError.appNotInstalled) {
      try await installer.install()
    }
  }

  @Test("Remove works when the app runs from a disk image")
  func removeWorksFromDiskImage() async throws {
    let root = try makeRoot()
    defer { removeRoot(root) }
    let app = try makeApp(in: root)
    let target = app.appendingPathComponent("Contents/Resources/Skills/holeberry")
    let location = root.appendingPathComponent("link/holeberry")
    try fileManager.createDirectory(
      at: location.deletingLastPathComponent(),
      withIntermediateDirectories: true
    )
    try fileManager.createSymbolicLink(atPath: location.path, withDestinationPath: target.path)
    let link = makeLink(location: location, target: target)
    let installer = makeInstaller(
      bundleURL: URL(fileURLWithPath: "/Volumes/Test/Holeberry.app"),
      links: [link]
    )

    try await installer.remove()

    #expect((try? fileManager.attributesOfItem(atPath: location.path)) == nil)
  }

  @Test("Install throws target missing when a target is not in the app")
  func missingTarget() async throws {
    let root = try makeRoot()
    defer { removeRoot(root) }
    let app = try makeApp(in: root)
    let home = try makeHome(in: root)
    try fileManager.removeItem(at: app.appendingPathComponent("Contents/Resources/Skills/holeberry"))
    let installer = ManagedLinkInstaller.agentSkill(bundleURL: app, home: home)
    let location = home.appendingPathComponent(".agents/skills/holeberry")

    await #expect(throws: ManagedLinkError.targetMissing) {
      try await installer.install()
    }
    #expect((try? fileManager.attributesOfItem(atPath: location.path)) == nil)
  }

  @Test("A read-only parent folder uses the privileged linker")
  func readOnlyFolderUsesPrivilegedLinker() async throws {
    guard getuid() != 0 else { return }
    let root = try makeRoot()
    let parent = root.appendingPathComponent("readonly", isDirectory: true)
    defer {
      try? fileManager.setAttributes([.posixPermissions: 0o755], ofItemAtPath: parent.path)
      removeRoot(root)
    }
    let app = try makeApp(in: root)
    let target = app.appendingPathComponent("Contents/Resources/Skills/holeberry")
    try fileManager.createDirectory(at: parent, withIntermediateDirectories: true)
    let location = parent.appendingPathComponent("holeberry")
    let link = makeLink(location: location, target: target)
    let mock = MockPrivilegedLinking()
    let installer = makeInstaller(bundleURL: app, links: [link], privileged: mock)
    try fileManager.setAttributes([.posixPermissions: 0o555], ofItemAtPath: parent.path)

    try await installer.install()

    #expect(mock.createLinkCallCount == 1)
    #expect(mock.createLinkLastArgs == link)

    try fileManager.setAttributes([.posixPermissions: 0o755], ofItemAtPath: parent.path)
    try fileManager.createSymbolicLink(atPath: location.path, withDestinationPath: target.path)
    try fileManager.setAttributes([.posixPermissions: 0o555], ofItemAtPath: parent.path)

    try await installer.remove()

    #expect(mock.removeLinkCallCount == 1)
    #expect(mock.removeLinkLastArgs == link)
  }

  @Test("A read-only parent folder without a privileged linker fails")
  func readOnlyFolderWithoutPrivilegedLinkerFails() async throws {
    guard getuid() != 0 else { return }
    let root = try makeRoot()
    let parent = root.appendingPathComponent("readonly", isDirectory: true)
    defer {
      try? fileManager.setAttributes([.posixPermissions: 0o755], ofItemAtPath: parent.path)
      removeRoot(root)
    }
    let app = try makeApp(in: root)
    let target = app.appendingPathComponent("Contents/Resources/Skills/holeberry")
    try fileManager.createDirectory(at: parent, withIntermediateDirectories: true)
    let location = parent.appendingPathComponent("holeberry")
    let link = makeLink(location: location, target: target)
    let installer = makeInstaller(bundleURL: app, links: [link])
    try fileManager.setAttributes([.posixPermissions: 0o555], ofItemAtPath: parent.path)

    await #expect {
      try await installer.install()
    } throws: { error in
      guard let linkError = error as? ManagedLinkError,
        case .failed(let message) = linkError
      else {
        Issue.record("Expected .failed, got \(error)")
        return false
      }
      return !message.isEmpty
    }
  }

  @Test("A cancelled privileged linker error is thrown as cancelled")
  func cancelledPrivilegedLinkerError() async throws {
    guard getuid() != 0 else { return }
    let root = try makeRoot()
    let parent = root.appendingPathComponent("readonly", isDirectory: true)
    defer {
      try? fileManager.setAttributes([.posixPermissions: 0o755], ofItemAtPath: parent.path)
      removeRoot(root)
    }
    let app = try makeApp(in: root)
    let target = app.appendingPathComponent("Contents/Resources/Skills/holeberry")
    try fileManager.createDirectory(at: parent, withIntermediateDirectories: true)
    let location = parent.appendingPathComponent("holeberry")
    let link = makeLink(location: location, target: target)
    let mock = MockPrivilegedLinking()
    mock.createLinkErrorStub = .cancelled
    let installer = makeInstaller(bundleURL: app, links: [link], privileged: mock)
    try fileManager.setAttributes([.posixPermissions: 0o555], ofItemAtPath: parent.path)

    await #expect(throws: ManagedLinkError.cancelled) {
      try await installer.install()
    }
    #expect(mock.createLinkCallCount == 1)
  }

  @Test("The command line tool installer requires the helper in the app")
  func commandLineToolRequiresHelper() async throws {
    let root = try makeRoot()
    defer { removeRoot(root) }
    let app = try makeApp(in: root)
    try fileManager.removeItem(at: app.appendingPathComponent("Contents/Helpers/holeberry"))
    let installer = ManagedLinkInstaller.commandLineTool(bundleURL: app)

    await #expect(throws: ManagedLinkError.targetMissing) {
      try await installer.install()
    }
  }

  @Test("A privileged install failure after a foreign file appears throws conflict")
  func privilegedInstallFailureBecomesConflict() async throws {
    guard getuid() != 0 else { return }
    let root = try makeRoot()
    let parent = root.appendingPathComponent("readonly", isDirectory: true)
    defer {
      try? fileManager.setAttributes([.posixPermissions: 0o755], ofItemAtPath: parent.path)
      removeRoot(root)
    }
    let app = try makeApp(in: root)
    let target = app.appendingPathComponent("Contents/Resources/Skills/holeberry")
    try fileManager.createDirectory(at: parent, withIntermediateDirectories: true)
    let location = parent.appendingPathComponent("holeberry")
    let link = makeLink(location: location, target: target)
    let mock = MockPrivilegedLinking()
    let parentPath = parent.path
    let locationPath = location.path
    let foreignData = Data("foreign".utf8)
    mock.createLinkHandler = { _ in
      let manager = FileManager.default
      try? manager.setAttributes([.posixPermissions: 0o755], ofItemAtPath: parentPath)
      manager.createFile(atPath: locationPath, contents: foreignData)
      try? manager.setAttributes([.posixPermissions: 0o555], ofItemAtPath: parentPath)
      return .failure(.failed("The change failed."))
    }
    let installer = makeInstaller(bundleURL: app, links: [link], privileged: mock)
    try fileManager.setAttributes([.posixPermissions: 0o555], ofItemAtPath: parent.path)

    await #expect(throws: ManagedLinkError.conflict(path: location.path)) {
      try await installer.install()
    }
    #expect(mock.createLinkCallCount == 1)
    #expect(fileManager.contents(atPath: location.path) == foreignData)
  }

  @Test("A privileged remove failure after a foreign file appears throws conflict")
  func privilegedRemoveFailureBecomesConflict() async throws {
    guard getuid() != 0 else { return }
    let root = try makeRoot()
    let parent = root.appendingPathComponent("readonly", isDirectory: true)
    defer {
      try? fileManager.setAttributes([.posixPermissions: 0o755], ofItemAtPath: parent.path)
      removeRoot(root)
    }
    let app = try makeApp(in: root)
    let target = app.appendingPathComponent("Contents/Resources/Skills/holeberry")
    try fileManager.createDirectory(at: parent, withIntermediateDirectories: true)
    let location = parent.appendingPathComponent("holeberry")
    try fileManager.createSymbolicLink(atPath: location.path, withDestinationPath: target.path)
    let link = makeLink(location: location, target: target)
    let mock = MockPrivilegedLinking()
    let parentPath = parent.path
    let locationPath = location.path
    let foreignData = Data("foreign".utf8)
    mock.removeLinkHandler = { _ in
      let manager = FileManager.default
      try? manager.setAttributes([.posixPermissions: 0o755], ofItemAtPath: parentPath)
      try? manager.removeItem(atPath: locationPath)
      manager.createFile(atPath: locationPath, contents: foreignData)
      try? manager.setAttributes([.posixPermissions: 0o555], ofItemAtPath: parentPath)
      return .failure(.failed("The change failed."))
    }
    let installer = makeInstaller(bundleURL: app, links: [link], privileged: mock)
    try fileManager.setAttributes([.posixPermissions: 0o555], ofItemAtPath: parent.path)

    await #expect(throws: ManagedLinkError.conflict(path: location.path)) {
      try await installer.remove()
    }
    #expect(mock.removeLinkCallCount == 1)
    #expect(fileManager.contents(atPath: location.path) == foreignData)
  }

  private func makeRoot() throws -> URL {
    let root = fileManager.temporaryDirectory
      .appendingPathComponent("HoleberryManagedLink-\(UUID().uuidString)", isDirectory: true)
    try fileManager.createDirectory(at: root, withIntermediateDirectories: true)
    return root
  }

  private func removeRoot(_ root: URL) {
    try? fileManager.removeItem(at: root)
  }

  private func makeApp(in root: URL) throws -> URL {
    let app = root.appendingPathComponent("Holeberry.app", isDirectory: true)
    let helpers = app.appendingPathComponent("Contents/Helpers", isDirectory: true)
    try fileManager.createDirectory(at: helpers, withIntermediateDirectories: true)
    fileManager.createFile(atPath: helpers.appendingPathComponent("holeberry").path, contents: Data())
    let skill = app.appendingPathComponent("Contents/Resources/Skills/holeberry", isDirectory: true)
    try fileManager.createDirectory(at: skill, withIntermediateDirectories: true)
    return app
  }

  private func makeHome(in root: URL) throws -> URL {
    let home = root.appendingPathComponent("home", isDirectory: true)
    try fileManager.createDirectory(at: home, withIntermediateDirectories: true)
    return home
  }

  private func makeLink(location: URL, target: URL) -> ManagedLink {
    ManagedLink(
      location: location,
      target: target,
      ownedSuffix: ".app/Contents/Resources/Skills/holeberry"
    )
  }

  private func makeInstaller(
    bundleURL: URL,
    links: [ManagedLink],
    privileged: (any PrivilegedLinking)? = nil
  ) -> ManagedLinkInstaller {
    ManagedLinkInstaller(bundleURL: bundleURL, privileged: privileged) {
      links
    }
  }
}

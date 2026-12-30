import Darwin
import Foundation
import HoleberryCoreTestSupport
import Testing

@testable import HoleberryCore

private func fileMode(atPath path: String) -> mode_t? {
  var info = stat()
  guard lstat(path, &info) == 0 else { return nil }
  return info.st_mode & 0o777
}

private func isSocket(atPath path: String) -> Bool {
  var info = stat()
  guard lstat(path, &info) == 0 else { return false }
  return (info.st_mode & S_IFMT) == S_IFSOCK
}

private func isSymbolicLink(atPath path: String) -> Bool {
  var info = stat()
  guard lstat(path, &info) == 0 else { return false }
  return (info.st_mode & S_IFMT) == S_IFLNK
}

private func makeStaleSocket(atPath path: String) throws {
  let fd = socket(AF_UNIX, SOCK_STREAM, 0)
  guard fd >= 0 else {
    throw TestClientError.system(errno)
  }
  defer { _ = Darwin.close(fd) }
  var address = try unixAddress(path: path)
  let result = withUnsafePointer(to: &address) { pointer in
    pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) { sockaddrPointer in
      Darwin.bind(fd, sockaddrPointer, socklen_t(MemoryLayout<sockaddr_un>.size))
    }
  }
  guard result == 0 else {
    throw TestClientError.system(errno)
  }
}

private func sameJSONObject(_ actual: Data, _ expected: Data) throws -> Bool {
  let actualObject = try JSONSerialization.jsonObject(with: actual)
  let expectedObject = try JSONSerialization.jsonObject(with: expected)
  guard let actualDictionary = actualObject as? NSDictionary,
    let expectedDictionary = expectedObject as? NSDictionary
  else {
    return false
  }
  return actualDictionary.isEqual(expectedDictionary)
}

private func socketpairFds() throws -> [Int32] {
  var fds: [Int32] = [-1, -1]
  guard Darwin.socketpair(AF_UNIX, SOCK_STREAM, 0, &fds) == 0 else {
    throw TestClientError.system(errno)
  }
  return fds
}

@MainActor
private func makeListener(
  path: String,
  handler: MockAgentRequestHandling,
  verifier: any PeerVerifying = MockPeerVerifying(),
  readTimeout: TimeInterval = 60,
  keepOpenTimeout: TimeInterval = 60,
  maximumConnections: Int = 32
) -> AgentSocketListener {
  AgentSocketListener(
    path: path,
    verifier: verifier,
    readTimeout: readTimeout,
    keepOpenTimeout: keepOpenTimeout,
    maximumConnections: maximumConnections,
    handler: { request in await handler.handle(request) }
  )
}

@MainActor
private func verifyModes(existingFolder: Bool) async throws {
  let path = makeSocketPath()
  let folder = folderPath(for: path)
  if existingFolder {
    try FileManager.default.createDirectory(atPath: folder, withIntermediateDirectories: false)
    guard chmod(folder, 0o755) == 0 else {
      throw TestClientError.system(errno)
    }
  }
  let listener = makeListener(path: path, handler: MockAgentRequestHandling())
  defer {
    listener.stop()
    removeSocketFolder(path)
  }

  try listener.start()

  #expect(fileMode(atPath: folder) == 0o700)
  #expect(fileMode(atPath: path) == 0o600)
}

@MainActor
@Suite("AgentSocket")
struct AgentSocketTests {
  @Test("Location uses the app support folder and debug socket name")
  func location() {
    let home = URL(fileURLWithPath: "/Users/example")
    #expect(
      AgentSocketLocation.path(home: home, isDebugBuild: false)
        == "/Users/example/Library/Application Support/Holeberry/agent.sock"
    )
    #expect(
      AgentSocketLocation.path(home: home, isDebugBuild: true)
        == "/Users/example/Library/Application Support/Holeberry/agent-debug.sock"
    )
  }

  @Test("One request receives its reply as one line")
  func oneRequest() async throws {
    let path = makeSocketPath()
    let mock = MockAgentRequestHandling()
    let reply = AgentReply.success(.action(message: "Blocking is paused."), problems: [])
    mock.handleStub = reply
    let listener = makeListener(path: path, handler: mock)
    defer {
      listener.stop()
      removeSocketFolder(path)
    }

    try listener.start()
    let client = try await TestSocketClient.connect(to: path)
    defer { client.close() }
    try await client.write(Data(#"{"version":1,"command":"status"}"#.utf8) + Data([0x0A]))

    let line = try await client.readLine()

    #expect(line.last == 0x0A)
    #expect(!line.dropLast().contains(0x0A))
    #expect(try sameJSONObject(line, AgentMessageCoding.encode(reply)))
    #expect(mock.handleCallCount == 1)
    #expect(mock.handleLastArgs == AgentRequest(command: .status, serverID: nil))
  }

  @Test("Two clients at once get replies independently")
  func concurrentClients() async throws {
    let path = makeSocketPath()
    let gate = CallGate()
    let mock = MockAgentRequestHandling()
    mock.handleHandler = { request in
      if request.command == .status {
        await gate.wait()
        return .success(.action(message: "first"), problems: [])
      }
      return .success(.action(message: "second"), problems: [])
    }
    let listener = makeListener(path: path, handler: mock)
    defer {
      listener.stop()
      removeSocketFolder(path)
    }
    try listener.start()
    let first = try await TestSocketClient.connect(to: path)
    defer { first.close() }
    let second = try await TestSocketClient.connect(to: path)
    defer { second.close() }

    try await first.write(Data(#"{"version":1,"command":"status"}"#.utf8) + Data([0x0A]))
    await waitUntil { gate.waitingCount == 1 }
    try await second.write(Data(#"{"version":1,"command":"stats"}"#.utf8) + Data([0x0A]))

    let secondLine = try await second.readLine()
    #expect(
      try sameJSONObject(
        secondLine,
        AgentMessageCoding.encode(.success(.action(message: "second"), problems: []))
      )
    )
    gate.releaseAll()
    let firstLine = try await first.readLine()
    #expect(
      try sameJSONObject(
        firstLine,
        AgentMessageCoding.encode(.success(.action(message: "first"), problems: []))
      )
    )
  }

  @Test("Folder and socket modes are 0700 and 0600")
  func modes() async throws {
    try await verifyModes(existingFolder: false)
    try await verifyModes(existingFolder: true)
  }

  @Test("A dead socket file is replaced")
  func deadSocketFile() async throws {
    let path = makeSocketPath()
    let folder = folderPath(for: path)
    try FileManager.default.createDirectory(atPath: folder, withIntermediateDirectories: false)
    try makeStaleSocket(atPath: path)
    let listener = makeListener(path: path, handler: MockAgentRequestHandling())
    defer {
      listener.stop()
      removeSocketFolder(path)
    }

    try listener.start()

    #expect(isSocket(atPath: path))
    let client = try await TestSocketClient.connect(to: path)
    defer { client.close() }
    try await client.write(Data(#"{"version":1,"command":"status"}"#.utf8) + Data([0x0A]))
    _ = try await client.readLine()
  }

  @Test("A regular file at the socket path is refused and left alone")
  func regularFile() async throws {
    let path = makeSocketPath()
    let folder = folderPath(for: path)
    try FileManager.default.createDirectory(atPath: folder, withIntermediateDirectories: false)
    defer { removeSocketFolder(path) }
    let original = Data("keep-me".utf8)
    try original.write(to: URL(fileURLWithPath: path))
    let listener = makeListener(path: path, handler: MockAgentRequestHandling())

    do {
      try listener.start()
      Issue.record("Expected start to fail for a regular file")
    } catch {
      #expect(error == .system(ENOTSOCK))
    }
    #expect(try Data(contentsOf: URL(fileURLWithPath: path)) == original)
  }

  @Test("A folder at the socket path is refused and left alone")
  func folderAtPath() async throws {
    let path = makeSocketPath()
    let folder = folderPath(for: path)
    try FileManager.default.createDirectory(atPath: folder, withIntermediateDirectories: false)
    defer { removeSocketFolder(path) }
    try FileManager.default.createDirectory(atPath: path, withIntermediateDirectories: false)
    let listener = makeListener(path: path, handler: MockAgentRequestHandling())

    do {
      try listener.start()
      Issue.record("Expected start to fail for a folder")
    } catch {
      #expect(error == .system(ENOTSOCK))
    }
    #expect(FileManager.default.fileExists(atPath: path))
  }

  @Test("A symbolic link at the socket path is not touched")
  func symbolicLink() async throws {
    let path = makeSocketPath()
    let folder = folderPath(for: path)
    try FileManager.default.createDirectory(atPath: folder, withIntermediateDirectories: false)
    defer { removeSocketFolder(path) }
    let target = folder + "/target"
    let targetData = Data("target".utf8)
    try targetData.write(to: URL(fileURLWithPath: target))
    try FileManager.default.createSymbolicLink(atPath: path, withDestinationPath: target)
    let listener = makeListener(path: path, handler: MockAgentRequestHandling())

    do {
      try listener.start()
      Issue.record("Expected start to fail for a symbolic link")
    } catch {
      #expect(error == .system(ENOTSOCK))
    }
    #expect(isSymbolicLink(atPath: path))
    #expect(try Data(contentsOf: URL(fileURLWithPath: target)) == targetData)
  }

  @Test("A second listener on a live path fails with inUse")
  func livePathInUse() async throws {
    let path = makeSocketPath()
    let first = makeListener(path: path, handler: MockAgentRequestHandling())
    let second = makeListener(path: path, handler: MockAgentRequestHandling())
    defer {
      first.stop()
      second.stop()
      removeSocketFolder(path)
    }
    try first.start()

    do {
      try second.start()
      Issue.record("Expected the second listener to fail")
    } catch {
      #expect(error == .inUse)
    }
    let client = try await TestSocketClient.connect(to: path)
    defer { client.close() }
    try await client.write(Data(#"{"version":1,"command":"servers"}"#.utf8) + Data([0x0A]))
    let line = try await client.readLine()
    #expect(
      try sameJSONObject(line, AgentMessageCoding.encode(.success(.servers([]), problems: [])))
    )
  }

  @Test("A client that sends nothing or trickles bytes is closed at the read timeout")
  func readTimeoutCloses() async throws {
    let path = makeSocketPath()
    let mock = MockAgentRequestHandling()
    mock.handleStub = .success(.action(message: "ok"), problems: [])
    let listener = makeListener(path: path, handler: mock, readTimeout: 1)
    defer {
      listener.stop()
      removeSocketFolder(path)
    }
    try listener.start()

    let silent = try await TestSocketClient.connect(to: path)
    let silentClosed = await silent.waitForClose()
    silent.close()
    #expect(silentClosed)
    #expect(mock.handleCallCount == 0)

    let trickle = try await TestSocketClient.connect(to: path, sending: Data([0x20]))
    let sender = Task {
      while !Task.isCancelled {
        try? await Task.sleep(for: .milliseconds(50))
        guard !Task.isCancelled else { return }
        do {
          try await trickle.writeByte(0x20)
        } catch {
          return
        }
      }
    }
    let trickleClosed = await trickle.waitForClose()
    sender.cancel()
    _ = await sender.value
    trickle.close()
    #expect(trickleClosed)
    #expect(mock.handleCallCount == 0)

    let nextRequest = Data(#"{"version":1,"command":"status"}"#.utf8) + Data([0x0A])
    let next = try await TestSocketClient.connect(to: path, sending: nextRequest)
    defer { next.close() }
    let line = try await next.readLine()
    #expect(
      try sameJSONObject(
        line,
        AgentMessageCoding.encode(.success(.action(message: "ok"), problems: []))
      )
    )
    #expect(mock.handleCallCount == 1)
  }

  @Test("A line over 65,536 bytes without a newline is badRequest")
  func overLimitLine() async throws {
    let path = makeSocketPath()
    let mock = MockAgentRequestHandling()
    let listener = makeListener(path: path, handler: mock)
    defer {
      listener.stop()
      removeSocketFolder(path)
    }
    try listener.start()
    let client = try await TestSocketClient.connect(to: path)
    defer { client.close() }

    try await client.write(Data(repeating: 0x61, count: AgentMessageCoding.maximumRequestBytes))
    let line = try await client.readLine()

    #expect(
      try sameJSONObject(
        line,
        AgentMessageCoding.encode(
          .failure(AgentError(code: .badRequest, message: "The request is not valid."))
        )
      )
    )
    #expect(mock.handleCallCount == 0)
  }

  @Test("A line of exactly 65,536 bytes with a newline reaches the decoder")
  func exactLimitLine() async throws {
    let path = makeSocketPath()
    let mock = MockAgentRequestHandling()
    mock.handleStub = .success(.servers([]), problems: [])
    let listener = makeListener(path: path, handler: mock)
    defer {
      listener.stop()
      removeSocketFolder(path)
    }
    try listener.start()
    let client = try await TestSocketClient.connect(to: path)
    defer { client.close() }

    var request = Data(#"{"version":1,"command":"servers"}"#.utf8)
    request.append(Data(repeating: 0x20, count: 65_535 - request.count))
    request.append(0x0A)
    #expect(request.count == 65_536)

    try await client.write(request)
    let line = try await client.readLine()

    #expect(
      try sameJSONObject(line, AgentMessageCoding.encode(.success(.servers([]), problems: [])))
    )
    #expect(mock.handleCallCount == 1)
  }

  @Test("A line that does not decode returns its AgentError without calling the handler")
  func invalidLine() async throws {
    let path = makeSocketPath()
    let mock = MockAgentRequestHandling()
    let listener = makeListener(path: path, handler: mock)
    defer {
      listener.stop()
      removeSocketFolder(path)
    }
    try listener.start()
    let client = try await TestSocketClient.connect(to: path)
    defer { client.close() }

    try await client.write(Data(#"{"version":1,"command":"unknown"}"#.utf8) + Data([0x0A]))
    let line = try await client.readLine()

    #expect(
      try sameJSONObject(
        line,
        AgentMessageCoding.encode(
          .failure(AgentError(code: .badRequest, message: "The request is not valid."))
        )
      )
    )
    #expect(mock.handleCallCount == 0)
  }

  @Test("A rejected peer is closed with no reply and the handler is not called")
  func verifierRejects() async throws {
    let path = makeSocketPath()
    let verifier = MockPeerVerifying()
    verifier.acceptsStub = false
    let mock = MockAgentRequestHandling()
    let listener = makeListener(path: path, handler: mock, verifier: verifier)
    defer {
      listener.stop()
      removeSocketFolder(path)
    }
    try listener.start()
    let client = try await TestSocketClient.connect(to: path)
    defer { client.close() }

    await waitUntil { verifier.acceptsCallCount == 1 }
    #expect(verifier.acceptsLastSocket != nil)
    #expect(await client.waitForClose())
    #expect(mock.handleCallCount == 0)
  }

  @Test("A listener at its connection limit closes extra clients until one closes")
  func connectionLimit() async throws {
    let path = makeSocketPath()
    let verifier = MockPeerVerifying()
    let mock = MockAgentRequestHandling()
    mock.handleStub = .success(.action(message: "ok"), problems: [])
    let listener = makeListener(
      path: path,
      handler: mock,
      verifier: verifier,
      maximumConnections: 2
    )
    defer {
      listener.stop()
      removeSocketFolder(path)
    }
    try listener.start()
    let first = try await TestSocketClient.connect(to: path)
    let second = try await TestSocketClient.connect(to: path)
    defer { second.close() }
    await waitUntil { verifier.acceptsCallCount == 2 }

    let third = try await TestSocketClient.connect(to: path)
    defer { third.close() }
    #expect(await third.waitForClose())
    #expect(mock.handleCallCount == 0)

    first.close()

    let request = Data(#"{"version":1,"command":"status"}"#.utf8) + Data([0x0A])
    let deadline = ContinuousClock.now + .seconds(Int(awaitedEventTimeout))
    var reply: Data?
    while ContinuousClock.now < deadline {
      if let candidate = try? await TestSocketClient.connect(to: path, sending: request) {
        defer { candidate.close() }
        if let line = try? await candidate.readLine() {
          reply = line
          break
        }
      }
      try? await Task.sleep(for: .milliseconds(10))
    }
    let line = try #require(reply)
    #expect(
      try sameJSONObject(
        line,
        AgentMessageCoding.encode(.success(.action(message: "ok"), problems: []))
      )
    )
    #expect(mock.handleCallCount == 1)
  }

  @Test("The connection stays open after the reply until keepOpenTimeout")
  func keepOpenTimeout() async throws {
    let path = makeSocketPath()
    let mock = MockAgentRequestHandling()
    mock.handleStub = .success(.action(message: "ok"), problems: [])
    let listener = makeListener(path: path, handler: mock, keepOpenTimeout: 2)
    defer {
      listener.stop()
      removeSocketFolder(path)
    }
    try listener.start()
    let client = try await TestSocketClient.connect(to: path)
    defer { client.close() }

    let request = Data(#"{"version":1,"command":"status"}"#.utf8) + Data([0x0A])
    let result = try await client.writeReadCheckOpenAndWrite(
      request: request,
      ignored: Data("ignored".utf8)
    )

    #expect(
      try sameJSONObject(
        result.line,
        AgentMessageCoding.encode(.success(.action(message: "ok"), problems: []))
      )
    )
    #expect(!result.closedWhileWaiting)
    #expect(await client.waitForClose())
  }

  @Test("A client that closes before the reply does not stop the next client")
  func clientClosesBeforeReply() async throws {
    let path = makeSocketPath()
    let gate = CallGate()
    let mock = MockAgentRequestHandling()
    mock.handleHandler = { request in
      if request.command == .status {
        await gate.wait()
        return .success(.action(message: "late"), problems: [])
      }
      return .success(.action(message: "next"), problems: [])
    }
    let listener = makeListener(path: path, handler: mock)
    defer {
      listener.stop()
      removeSocketFolder(path)
    }
    try listener.start()
    let first = try await TestSocketClient.connect(to: path)
    try await first.write(Data(#"{"version":1,"command":"status"}"#.utf8) + Data([0x0A]))
    await waitUntil { gate.waitingCount == 1 }
    first.close()
    gate.releaseAll()

    let second = try await TestSocketClient.connect(to: path)
    defer { second.close() }
    try await second.write(Data(#"{"version":1,"command":"stats"}"#.utf8) + Data([0x0A]))
    let line = try await second.readLine()
    #expect(
      try sameJSONObject(
        line,
        AgentMessageCoding.encode(.success(.action(message: "next"), problems: []))
      )
    )
  }

  @Test("A client that closes its write side still gets the reply")
  func clientShutsDownWrite() async throws {
    let path = makeSocketPath()
    let mock = MockAgentRequestHandling()
    let reply = AgentReply.success(.action(message: "done"), problems: [])
    mock.handleStub = reply
    let listener = makeListener(path: path, handler: mock)
    defer {
      listener.stop()
      removeSocketFolder(path)
    }
    try listener.start()
    let client = try await TestSocketClient.connect(to: path)
    defer { client.close() }

    try await client.write(Data(#"{"version":1,"command":"status"}"#.utf8) + Data([0x0A]))
    try await client.shutdownWrite()
    let line = try await client.readLine()

    #expect(try sameJSONObject(line, AgentMessageCoding.encode(reply)))
  }

  @Test("A client that never reads a large reply is closed at the write timeout")
  func keepOpenTimeoutNonReader() async throws {
    let path = makeSocketPath()
    let mock = MockAgentRequestHandling()
    mock.handleStub = .success(
      .action(message: String(repeating: "x", count: 2_000_000)),
      problems: []
    )
    let listener = makeListener(path: path, handler: mock, keepOpenTimeout: 1)
    defer {
      listener.stop()
      removeSocketFolder(path)
    }
    try listener.start()
    let request = Data(#"{"version":1,"command":"status"}"#.utf8) + Data([0x0A])
    let client = try await TestSocketClient.connect(to: path, sending: request)
    defer { client.close() }

    #expect(await client.waitForPeerCloseWithoutReading())
  }

  @Test("A client reading a large reply slowly is closed at the write timeout")
  func keepOpenTimeoutSlowReader() async throws {
    let path = makeSocketPath()
    let mock = MockAgentRequestHandling()
    mock.handleStub = .success(
      // 4096 bytes every 50 ms takes about 98 s for this reply.
      .action(message: String(repeating: "x", count: 8_000_000)),
      problems: []
    )
    let listener = makeListener(path: path, handler: mock, keepOpenTimeout: 1)
    defer {
      listener.stop()
      removeSocketFolder(path)
    }
    try listener.start()
    let request = Data(#"{"version":1,"command":"status"}"#.utf8) + Data([0x0A])
    let client = try await TestSocketClient.connect(to: path, sending: request)
    defer { client.close() }

    #expect(await client.waitForCloseWhileReadingSlowly())
  }

  @Test("A reply larger than one megabyte arrives complete")
  func bigReply() async throws {
    let path = makeSocketPath()
    let mock = MockAgentRequestHandling()
    let message = String(repeating: "x", count: 1_200_000)
    let reply = AgentReply.success(.action(message: message), problems: [])
    mock.handleStub = reply
    let listener = makeListener(path: path, handler: mock)
    defer {
      listener.stop()
      removeSocketFolder(path)
    }
    try listener.start()
    let client = try await TestSocketClient.connect(to: path)
    defer { client.close() }

    try await client.write(Data(#"{"version":1,"command":"status"}"#.utf8) + Data([0x0A]))
    let line = try await client.readLine()

    #expect(line.count > 1_000_000)
    #expect(try sameJSONObject(line, AgentMessageCoding.encode(reply)))
  }

  @Test("A path that is too long fails before touching the folder")
  func pathTooLong() {
    let folder = "/tmp/holeberry-" + String(repeating: "a", count: 120)
    let path = folder + "/agent.sock"
    let listener = makeListener(path: path, handler: MockAgentRequestHandling())

    do {
      try listener.start()
      Issue.record("Expected pathTooLong")
    } catch {
      #expect(error == .pathTooLong)
    }
    #expect(!FileManager.default.fileExists(atPath: folder))
  }

  @Test("stop removes the socket, closes connections and allows a restart")
  func stopRestarts() async throws {
    let path = makeSocketPath()
    let verifier = MockPeerVerifying()
    let mock = MockAgentRequestHandling()
    mock.handleStub = .success(.action(message: "ok"), problems: [])
    let listener = makeListener(path: path, handler: mock, verifier: verifier)
    defer {
      listener.stop()
      removeSocketFolder(path)
    }

    try listener.start()
    #expect(FileManager.default.fileExists(atPath: path))
    let first = try await TestSocketClient.connect(to: path)
    defer { first.close() }
    await waitUntil { verifier.acceptsCallCount == 1 }

    listener.stop()
    listener.stop()
    #expect(!FileManager.default.fileExists(atPath: path))
    #expect(await first.waitForClose())
    #expect(mock.handleCallCount == 0)

    try listener.start()
    #expect(isSocket(atPath: path))
    let second = try await TestSocketClient.connect(to: path)
    defer { second.close() }
    try await second.write(Data(#"{"version":1,"command":"status"}"#.utf8) + Data([0x0A]))
    let line = try await second.readLine()
    #expect(
      try sameJSONObject(
        line,
        AgentMessageCoding.encode(.success(.action(message: "ok"), problems: []))
      )
    )
    #expect(mock.handleCallCount == 1)
  }

  @Test("isAtPath is false before start and after stop, and true while running")
  func isAtPathTracksRunningListener() throws {
    let path = makeSocketPath()
    let listener = makeListener(path: path, handler: MockAgentRequestHandling())
    defer {
      listener.stop()
      removeSocketFolder(path)
    }

    #expect(!listener.isAtPath)
    try listener.start()
    #expect(listener.isAtPath)
    listener.stop()
    #expect(!listener.isAtPath)
  }

  @Test("isAtPath is false after the socket file is deleted")
  func isAtPathAfterDelete() throws {
    let path = makeSocketPath()
    let listener = makeListener(path: path, handler: MockAgentRequestHandling())
    defer {
      listener.stop()
      removeSocketFolder(path)
    }
    try listener.start()
    #expect(listener.isAtPath)
    guard unlink(path) == 0 else {
      throw TestClientError.system(errno)
    }

    #expect(!listener.isAtPath)
  }

  @Test("A listener whose socket file was deleted can start again and answer")
  func restartAfterDeletedSocketFile() async throws {
    let path = makeSocketPath()
    let mock = MockAgentRequestHandling()
    mock.handleStub = .success(.action(message: "ok"), problems: [])
    let listener = makeListener(path: path, handler: mock)
    defer {
      listener.stop()
      removeSocketFolder(path)
    }
    try listener.start()
    guard unlink(path) == 0 else {
      throw TestClientError.system(errno)
    }
    listener.stop()
    #expect(!listener.isAtPath)

    try listener.start()
    #expect(listener.isAtPath)
    let client = try await TestSocketClient.connect(to: path)
    defer { client.close() }
    try await client.write(Data(#"{"version":1,"command":"status"}"#.utf8) + Data([0x0A]))
    let line = try await client.readLine()
    #expect(
      try sameJSONObject(
        line,
        AgentMessageCoding.encode(.success(.action(message: "ok"), problems: []))
      )
    )
    #expect(mock.handleCallCount == 1)
  }

  @Test("stop leaves a replacement file at the socket path alone")
  func stopReplacementFile() async throws {
    let path = makeSocketPath()
    let listener = makeListener(path: path, handler: MockAgentRequestHandling())
    defer {
      listener.stop()
      removeSocketFolder(path)
    }
    try listener.start()
    guard unlink(path) == 0 else {
      throw TestClientError.system(errno)
    }
    let replacement = Data("replacement".utf8)
    try replacement.write(to: URL(fileURLWithPath: path))
    #expect(!listener.isAtPath)

    listener.stop()

    #expect(try Data(contentsOf: URL(fileURLWithPath: path)) == replacement)
  }

  @Test("stop shuts connections but does not cancel a running handler")
  func stopRunningHandler() async throws {
    let path = makeSocketPath()
    let gate = CallGate()
    let completed = CompletionFlag()
    let mock = MockAgentRequestHandling()
    mock.handleHandler = { _ in
      await gate.wait()
      await MainActor.run { completed.isSet = true }
      return .success(.action(message: "done"), problems: [])
    }
    let listener = makeListener(path: path, handler: mock)
    defer {
      listener.stop()
      removeSocketFolder(path)
    }
    try listener.start()
    let client = try await TestSocketClient.connect(to: path)
    defer { client.close() }
    try await client.write(Data(#"{"version":1,"command":"status"}"#.utf8) + Data([0x0A]))
    await waitUntil { gate.waitingCount == 1 }

    listener.stop()

    #expect(!FileManager.default.fileExists(atPath: path))
    #expect(await client.waitForClose())
    #expect(!completed.isSet)
    gate.releaseAll()
    await waitUntil { completed.isSet }
  }

  @Test("Releasing a running listener removes its socket")
  func releasingListenerStops() async throws {
    let path = makeSocketPath()
    defer { removeSocketFolder(path) }
    var listener: AgentSocketListener? = makeListener(
      path: path,
      handler: MockAgentRequestHandling()
    )
    try listener?.start()
    #expect(FileManager.default.fileExists(atPath: path))

    listener = nil

    #expect(!FileManager.default.fileExists(atPath: path))
  }

  @Test("start on a running listener does nothing")
  func startTwice() async throws {
    let path = makeSocketPath()
    let mock = MockAgentRequestHandling()
    mock.handleStub = .success(.action(message: "ok"), problems: [])
    let listener = makeListener(path: path, handler: mock)
    defer {
      listener.stop()
      removeSocketFolder(path)
    }
    try listener.start()
    var before = stat()
    #expect(lstat(path, &before) == 0)

    try listener.start()

    var after = stat()
    #expect(lstat(path, &after) == 0)
    #expect(before.st_ino == after.st_ino)
    #expect(before.st_dev == after.st_dev)
    let client = try await TestSocketClient.connect(to: path)
    defer { client.close() }
    try await client.write(Data(#"{"version":1,"command":"status"}"#.utf8) + Data([0x0A]))
    _ = try await client.readLine()
  }

  @Test("SignedPeerVerifier rejects the unsigned test process")
  func signedPeerVerifierRejectsTestProcess() throws {
    let fds = try socketpairFds()
    defer {
      _ = Darwin.close(fds[0])
      _ = Darwin.close(fds[1])
    }
    let verifier = SignedPeerVerifier(expectedIdentifier: "me.pedrovieira.holeberry.cli")

    #expect(!verifier.accepts(socket: fds[0]))
  }

  @Test("A real other process passes only its matching signature requirement")
  func signedPeerVerifierDecisionForOtherProcess() async throws {
    let path = makeSocketPath()
    let folder = folderPath(for: path)
    try FileManager.default.createDirectory(atPath: folder, withIntermediateDirectories: false)
    let listeningDescriptor = try await runOnClientQueue {
      try makeListeningUnixSocket(path: path)
    }
    let inputPipe = Pipe()
    let process = Process()
    process.executableURL = URL(fileURLWithPath: "/usr/bin/nc")
    process.arguments = ["-U", path]
    process.standardInput = inputPipe
    process.standardOutput = FileHandle.nullDevice
    process.standardError = FileHandle.nullDevice
    var acceptedDescriptor: Int32?
    var processStarted = false
    defer {
      if let acceptedDescriptor {
        _ = Darwin.close(acceptedDescriptor)
      }
      _ = Darwin.close(listeningDescriptor)
      try? inputPipe.fileHandleForWriting.close()
      try? inputPipe.fileHandleForReading.close()
      if process.isRunning {
        process.terminate()
      }
      removeSocketFolder(path)
    }
    do {
      try process.run()
      processStarted = true
      let accepted = try await runOnClientQueue {
        try acceptWithDeadline(listeningDescriptor: listeningDescriptor)
      }
      acceptedDescriptor = accepted
      let token = try await runOnClientQueue {
        SignedPeerVerifier.peerAuditToken(socket: accepted)
      }
      let auditToken = try #require(token)
      let matchesNc = try await runOnClientQueue {
        SignedPeerVerifier.signatureMatches(
          auditToken: auditToken,
          requirementText: #"anchor apple and identifier "com.apple.nc""#
        )
      }
      #expect(matchesNc)
      let matchesOther = try await runOnClientQueue {
        SignedPeerVerifier.signatureMatches(
          auditToken: auditToken,
          requirementText: #"anchor apple and identifier "com.apple.other""#
        )
      }
      #expect(!matchesOther)
      let realRequirement = try #require(
        SignedPeerVerifier.requirementText(
          identifier: "me.pedrovieira.holeberry.cli",
          team: "ABCDE12345"
        )
      )
      let matchesCommand = try await runOnClientQueue {
        SignedPeerVerifier.signatureMatches(
          auditToken: auditToken,
          requirementText: realRequirement
        )
      }
      #expect(!matchesCommand)
      let matchesInvalid = try await runOnClientQueue {
        SignedPeerVerifier.signatureMatches(
          auditToken: auditToken,
          requirementText: "not a valid requirement"
        )
      }
      #expect(!matchesInvalid)
    } catch {
      if processStarted {
        await stopProcessAndWait(process)
      }
      throw error
    }
    await stopProcessAndWait(process)
  }

  @Test("SignedPeerVerifier validates teams and identifiers for the requirement")
  func signedPeerVerifierRules() {
    #expect(SignedPeerVerifier.validatedTeamIdentifier("ABCDE12345") == "ABCDE12345")
    #expect(SignedPeerVerifier.validatedTeamIdentifier("ABCDE\"12345") == nil)
    #expect(SignedPeerVerifier.validatedTeamIdentifier("") == nil)
    #expect(SignedPeerVerifier.validatedTeamIdentifier(nil) == nil)
    #expect(
      SignedPeerVerifier.validatedIdentifier("me.pedrovieira.holeberry.cli")
        == "me.pedrovieira.holeberry.cli"
    )
    #expect(SignedPeerVerifier.validatedIdentifier("me.pedrovieira.holeberry.cli_v2") == nil)
    #expect(SignedPeerVerifier.validatedIdentifier("me.pedrovieira.holeberry\"cli") == nil)
    #expect(SignedPeerVerifier.validatedIdentifier("") == nil)
    #expect(
      SignedPeerVerifier.requirementText(
        identifier: "me.pedrovieira.holeberry.cli",
        team: "ABCDE12345"
      )
        == #"anchor apple generic and identifier "me.pedrovieira.holeberry.cli" and certificate leaf[subject.OU] = "ABCDE12345""#
    )
    #expect(
      SignedPeerVerifier.requirementText(
        identifier: "me.pedrovieira.holeberry.cli",
        team: "ABCDE\"12345"
      ) == nil
    )
  }

  #if DEBUG
    @Test("SameUserPeerVerifier accepts the test process")
    func sameUserPeerVerifierAcceptsTestProcess() throws {
      let fds = try socketpairFds()
      defer {
        _ = Darwin.close(fds[0])
        _ = Darwin.close(fds[1])
      }
      let verifier = SameUserPeerVerifier()

      #expect(verifier.accepts(socket: fds[0]))
    }
  #endif
}

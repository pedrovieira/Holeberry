import Foundation
import HoleberryCoreTestSupport
import Testing

@testable import HoleberryCore

private func makeTestHome() throws -> URL {
  let home = URL(fileURLWithPath: "/tmp/hb-\(UUID().uuidString.prefix(8))")
  let support = home.appendingPathComponent("Library/Application Support", isDirectory: true)
  try FileManager.default.createDirectory(at: support, withIntermediateDirectories: true)
  return home
}

private func drainMainQueue() async {
  await withCheckedContinuation { continuation in
    DispatchQueue.main.async {
      continuation.resume()
    }
  }
}

@MainActor
@Suite("AgentAccess")
struct AgentAccessTests {
  @Test("Access on starts the debug socket and answers a servers request")
  func startsListenerAndAnswersRequest() async throws {
    let home = try makeTestHome()
    defer { try? FileManager.default.removeItem(at: home) }
    var permissions = AgentPermissions.defaultValue
    permissions.isEnabled = true
    let permissionsStore = MockAgentPermissionsStore(permissions: permissions)
    let serverOperator = MockServerOperator()
    let server = ServerConfig(label: "Home", url: "http://home.lan", version: .v6)
    serverOperator.servers = [server]
    let access = AgentAccess(
      permissionsStore: permissionsStore,
      serverOperator: serverOperator,
      blocking: MockBlockingControlling(),
      unblocks: MockDomainUnblocking(),
      scheduler: TaskPollScheduler(),
      home: home,
      onGravityOutcomes: { _ in }
    )
    defer { access.stop() }
    let path = home.appendingPathComponent(
      "Library/Application Support/Holeberry/agent-debug.sock"
    ).path

    access.start()
    await waitUntil { FileManager.default.fileExists(atPath: path) }
    let client = try await TestSocketClient.connect(to: path)
    defer { client.close() }
    try await client.write(Data(#"{"version":1,"command":"servers"}"#.utf8) + Data([0x0A]))
    let line = try await client.readLine()
    let reply = try #require(try JSONSerialization.jsonObject(with: line) as? [String: Any])
    #expect(reply["ok"] as? Bool == true)
    let servers = try #require(reply["servers"] as? [[String: Any]])
    #expect(servers.count == 1)
    #expect(servers.first?["id"] as? String == server.id.uuidString)
    #expect(servers.first?["label"] as? String == "Home")
  }

  @Test("stop removes the socket file")
  func stopRemovesSocketFile() async throws {
    let home = try makeTestHome()
    defer { try? FileManager.default.removeItem(at: home) }
    var permissions = AgentPermissions.defaultValue
    permissions.isEnabled = true
    let access = AgentAccess(
      permissionsStore: MockAgentPermissionsStore(permissions: permissions),
      serverOperator: MockServerOperator(),
      blocking: MockBlockingControlling(),
      unblocks: MockDomainUnblocking(),
      scheduler: TaskPollScheduler(),
      home: home,
      onGravityOutcomes: { _ in }
    )
    defer { access.stop() }
    let path = home.appendingPathComponent(
      "Library/Application Support/Holeberry/agent-debug.sock"
    ).path

    access.start()
    await waitUntil { FileManager.default.fileExists(atPath: path) }
    #expect(FileManager.default.fileExists(atPath: path))

    access.stop()

    #expect(!FileManager.default.fileExists(atPath: path))
  }

  @Test("Access off creates no socket file")
  func accessOffCreatesNoSocket() async throws {
    let home = try makeTestHome()
    defer { try? FileManager.default.removeItem(at: home) }
    let access = AgentAccess(
      permissionsStore: MockAgentPermissionsStore(),
      serverOperator: MockServerOperator(),
      blocking: MockBlockingControlling(),
      unblocks: MockDomainUnblocking(),
      scheduler: TaskPollScheduler(),
      home: home,
      onGravityOutcomes: { _ in }
    )
    defer { access.stop() }
    let path = home.appendingPathComponent(
      "Library/Application Support/Holeberry/agent-debug.sock"
    ).path

    access.start()
    await drainMainQueue()

    #expect(!FileManager.default.fileExists(atPath: path))
  }

  @Test("A request reaches the given handler and the client gets its reply")
  func givenHandlerAnswersRequest() async throws {
    let path = makeSocketPath()
    var permissions = AgentPermissions.defaultValue
    permissions.isEnabled = true
    let handler = MockAgentRequestHandling()
    handler.handleStub = .success(.action(message: "done"), problems: [])
    let access = AgentAccess(
      permissionsStore: MockAgentPermissionsStore(permissions: permissions),
      scheduler: TaskPollScheduler(),
      handler: handler,
      path: path,
      makeVerifier: { MockPeerVerifying() }
    )
    defer {
      access.stop()
      removeSocketFolder(path)
    }

    access.start()
    await waitUntil { FileManager.default.fileExists(atPath: path) }
    let client = try await TestSocketClient.connect(to: path)
    defer { client.close() }
    try await client.write(Data(#"{"version":1,"command":"status"}"#.utf8) + Data([0x0A]))
    let line = try await client.readLine()

    let reply = try #require(try JSONSerialization.jsonObject(with: line) as? [String: Any])
    #expect(reply["ok"] as? Bool == true)
    #expect(reply["message"] as? String == "done")
    #expect(handler.handleCallCount == 1)
    #expect(handler.handleLastArgs == AgentRequest(command: .status, serverID: nil))
  }

  @Test("A rejecting verifier closes the client and does not call the handler")
  func rejectingVerifierSkipsHandler() async throws {
    let path = makeSocketPath()
    var permissions = AgentPermissions.defaultValue
    permissions.isEnabled = true
    let handler = MockAgentRequestHandling()
    let verifier = MockPeerVerifying()
    verifier.acceptsStub = false
    let access = AgentAccess(
      permissionsStore: MockAgentPermissionsStore(permissions: permissions),
      scheduler: TaskPollScheduler(),
      handler: handler,
      path: path,
      makeVerifier: { verifier }
    )
    defer {
      access.stop()
      removeSocketFolder(path)
    }

    access.start()
    await waitUntil { FileManager.default.fileExists(atPath: path) }
    let client = try await TestSocketClient.connect(to: path)
    defer { client.close() }

    await waitUntil { verifier.acceptsCallCount == 1 }
    #expect(await client.waitForClose())
    #expect(handler.handleCallCount == 0)
  }
}

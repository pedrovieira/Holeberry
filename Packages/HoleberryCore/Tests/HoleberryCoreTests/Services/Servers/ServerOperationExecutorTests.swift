import Foundation
import HoleberryCoreTestSupport
import Testing

@testable import HoleberryCore

@MainActor
@Suite("ServerOperationExecutor")
struct ServerOperationExecutorTests {
  private func makeConfig(label: String? = nil) -> ServerConfig {
    ServerConfig(label: label, url: "http://test.local", version: .v6)
  }

  private func makeHandle(id: UUID? = nil) -> ServerHandle {
    makeHandle(from: MockPiholeAPI(id: id ?? UUID()))
  }

  private func makeHandle(from api: MockPiholeAPI) -> ServerHandle {
    let connection = ServerConnection(client: api)
    return ServerHandle(
      connection: connection,
      unblocks: DomainUnblockCoordinator(
        serverID: api.id,
        connection: connection,
        store: MockTempUnblockStore(),
        policy: ConcreteDomainUnblockPolicyFactory().makePolicy(for: .pihole(api.version)))
    )
  }

  @Test("An unknown selected server fails without contacting anything")
  func missingTargetFails() async {
    let registry = ServerRegistry()
    let executor = ServerOperationExecutor(registry: registry)
    let missing = UUID()

    let results = await executor.run(.server(missing)) { _ in true }

    #expect(results.count == 1)
    #expect(results[missing] == .failure(.unknown("Server not found")))
  }

  @Test("A configured server without a handle fails")
  func handleLessTargetFails() async {
    let registry = ServerRegistry()
    let config = makeConfig()
    registry.replaceAll([config], handles: [:])
    let executor = ServerOperationExecutor(registry: registry)

    let results = await executor.run(.all) { _ in true }

    #expect(results.count == 1)
    #expect(results[config.id] == .failure(.unknown("Server not found")))
  }

  @Test("A no-target scope contacts no server")
  func noTargetDoesNothing() async {
    let registry = ServerRegistry()
    let first = makeConfig(label: "First")
    let second = makeConfig(label: "Second")
    let firstAPI = MockPiholeAPI(id: first.id)
    let secondAPI = MockPiholeAPI(id: second.id)
    registry.replaceAll(
      [first, second],
      handles: [first.id: makeHandle(from: firstAPI), second.id: makeHandle(from: secondAPI)]
    )
    let executor = ServerOperationExecutor(registry: registry)

    let results = await executor.run(.noTarget) { connection in
      _ = try await connection.checkStatus()
      return true
    }

    #expect(results.isEmpty)
    #expect(firstAPI.checkStatusCallCount == 0)
    #expect(secondAPI.checkStatusCallCount == 0)
  }

  @Test("A non-ServerError is wrapped as an unknown error")
  func nonServerErrorMapped() async {
    let registry = ServerRegistry()
    let config = makeConfig()
    registry.replaceAll([config], handles: [config.id: makeHandle(id: config.id)])
    let executor = ServerOperationExecutor(registry: registry)
    let error = URLError(.timedOut)

    let results = await executor.run(.server(config.id)) { _ -> Bool in
      throw error
    }

    #expect(results[config.id] == .failure(.unknown(error.localizedDescription)))
  }

  @Test("The target list is snapshotted before the operation awaits")
  func snapshotBeforeAwait() async {
    let registry = ServerRegistry()
    let config = makeConfig()
    registry.append(config, handle: makeHandle(id: config.id))
    let executor = ServerOperationExecutor(registry: registry)
    let gate = CallGate()

    let task = Task {
      await executor.run(.server(config.id)) { _ in
        await gate.wait()
        return true
      }
    }
    await waitUntil { gate.waitingCount == 1 }
    _ = registry.remove(id: config.id)
    gate.releaseAll()

    let results = await task.value
    #expect(results[config.id] == .success(true))
  }
}

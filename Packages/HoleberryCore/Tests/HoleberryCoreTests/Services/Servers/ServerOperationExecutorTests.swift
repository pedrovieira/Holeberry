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
    let firstHandle = MockPiholeService()
    let secondHandle = MockPiholeService()
    registry.replaceAll([first, second], handles: [first.id: firstHandle, second.id: secondHandle])
    let executor = ServerOperationExecutor(registry: registry)

    let results = await executor.run(.noTarget) { service in
      _ = try await service.checkStatus()
      return true
    }

    #expect(results.isEmpty)
    #expect(firstHandle.checkStatusCallCount == 0)
    #expect(secondHandle.checkStatusCallCount == 0)
  }

  @Test("A non-PiholeError is wrapped as an unknown error")
  func nonPiholeErrorMapped() async {
    let registry = ServerRegistry()
    let config = makeConfig()
    registry.replaceAll([config], handles: [config.id: MockPiholeService()])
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
    registry.append(config, handle: MockPiholeService())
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

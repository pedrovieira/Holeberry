import Combine
import Foundation
import HoleberryCoreTestSupport
import Testing

@testable import HoleberryCore

@MainActor
@Suite("ServerRegistry")
struct ServerRegistryTests {
  private func makeConfig(label: String? = nil, url: String = "http://test.local") -> ServerConfig {
    ServerConfig(label: label, url: url, version: .v6)
  }

  @Test("A new registry starts empty")
  func startsEmpty() {
    let registry = ServerRegistry()

    #expect(registry.servers.isEmpty)
    #expect(registry.handle(for: UUID()) == nil)
  }

  @Test("Appending publishes the server list once")
  func appendPublishesOnce() {
    let registry = ServerRegistry()
    var emissions = 0
    let cancellable = registry.serversPublisher.dropFirst().sink { _ in emissions += 1 }
    defer { cancellable.cancel() }

    registry.append(makeConfig(), handle: MockPiholeService())

    #expect(emissions == 1)
    #expect(registry.servers.count == 1)
  }

  @Test("Updating a config keeps its handle")
  func updateKeepsHandle() {
    let registry = ServerRegistry()
    let config = makeConfig(label: "Old")
    let handle = MockPiholeService()
    registry.append(config, handle: handle)

    var updated = config
    updated.label = "New"
    registry.update(updated)

    #expect(registry.servers.first?.label == "New")
    #expect(registry.handle(for: config.id) === handle)
  }

  @Test("Removing a server returns its handle")
  func removeReturnsHandle() {
    let registry = ServerRegistry()
    let config = makeConfig()
    let handle = MockPiholeService()
    registry.append(config, handle: handle)

    let removed = registry.remove(id: config.id)

    #expect(removed === handle)
    #expect(registry.servers.isEmpty)
    #expect(registry.handle(for: config.id) == nil)
  }

  @Test("Removing all handles keeps the configs")
  func removeAllHandlesKeepsConfigs() {
    let registry = ServerRegistry()
    let first = makeConfig(label: "First")
    let second = makeConfig(label: "Second")
    let firstHandle = MockPiholeService()
    let secondHandle = MockPiholeService()
    registry.replaceAll([first, second], handles: [first.id: firstHandle, second.id: secondHandle])

    let removed = registry.removeAllHandles()

    #expect(removed.count == 2)
    #expect(
      Set(removed.map { ObjectIdentifier($0) })
        == Set([ObjectIdentifier(firstHandle), ObjectIdentifier(secondHandle)]))
    #expect(registry.servers.map(\.id) == [first.id, second.id])
    #expect(registry.handle(for: first.id) == nil)
    #expect(registry.handle(for: second.id) == nil)
  }

  @Test("Snapshots follow the scope contract")
  func snapshotRules() {
    let registry = ServerRegistry()
    let first = makeConfig(label: "First", url: "http://first.local")
    let second = makeConfig(label: "Second", url: "http://second.local")
    let handle = MockPiholeService()
    registry.replaceAll([first, second], handles: [first.id: handle])

    let all = registry.snapshot(.all)
    #expect(all.map { $0.id } == [first.id, second.id])
    #expect(all[0].handle === handle)
    #expect(all[1].handle == nil)

    let unknown = UUID()
    let missing = registry.snapshot(.server(unknown))
    #expect(missing.count == 1)
    #expect(missing[0].id == unknown)
    #expect(missing[0].handle == nil)

    #expect(registry.snapshot(.noTarget).isEmpty)
  }

  @Test("Attaching a second handle traps")
  func attachHandleRejectsSecondHandle() async {
    await #expect(processExitsWith: .failure) {
      await MainActor.run {
        let registry = ServerRegistry()
        let config = ServerConfig(label: "A", url: "http://a.local", version: .v6)
        registry.append(config, handle: MockPiholeService())
        registry.attachHandle(MockPiholeService(), for: config.id)
      }
    }
  }
}

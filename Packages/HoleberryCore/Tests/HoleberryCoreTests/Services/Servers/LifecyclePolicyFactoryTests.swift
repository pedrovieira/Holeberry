import Foundation
import HoleberryCoreTestSupport
import Testing

@testable import HoleberryCore

@MainActor
@Suite("ServerLifecycleCoordinator unblock policy factory")
struct LifecyclePolicyFactoryTests {
  @Test("The factory is asked for each server's version at every handle build")
  func factoryIsAskedPerServerVersion() async throws {
    let v5 = ServerConfig(label: "Legacy", url: "http://legacy.local", version: .v5)
    let v6 = ServerConfig(label: "Home", url: "http://home.local", version: .v6)
    let storage = MockConnectionStore()
    storage.servers = [v5, v6]
    storage.credentials[v5.id] = "secret"
    storage.credentials[v6.id] = "secret"
    let factory = MockDNSClientFactory()
    var failHomeBuild = true
    factory.buildClientHandler = { config in
      if config.id == v6.id, failHomeBuild {
        throw ServerError.network("down")
      }
      return MockPiholeAPI(id: config.id, url: config.url, version: config.version)
    }
    let spy = SpyDomainUnblockPolicyFactory()
    let stack = makeServerStack(
      connections: storage,
      clientFactory: factory,
      unblockPolicyFactory: spy
    )

    #expect(
      spy.requestedKinds == [.pihole(.v5)],
      "start asks for each server it builds a handle for")
    #expect(
      stack.registry.handle(for: v6.id) == nil,
      "the failed build leaves the v6 server without a handle")

    #expect(stack.lifecycle.deleteServer(id: v5.id))
    try await stack.lifecycle.addServer(label: "Added", url: "http://added.local", credential: "")
    #expect(
      spy.requestedKinds == [.pihole(.v5), .pihole(.v6)],
      "addServer asks for the added server's version")

    failHomeBuild = false
    #expect(
      stack.lifecycle.updateServer(
        id: v6.id, label: nil, url: "http://home.local", credential: "replacement"),
      "the edit attaches a handle to the server that had none")
    #expect(
      spy.requestedKinds == [.pihole(.v5), .pihole(.v6), .pihole(.v6)],
      "the rebuilt handle asks for that server's version again")
  }

  @Test("Coordinators built by the lifecycle use the injected policy")
  func lifecycleCoordinatorsUseTheInjectedPolicy() async throws {
    let config = ServerConfig(label: "Home", url: "http://home.local", version: .v6)
    let api = MockPiholeAPI(id: config.id, url: config.url, version: .v6)
    let storage = MockConnectionStore()
    storage.servers = [config]
    storage.credentials[config.id] = "secret"
    let factory = MockDNSClientFactory()
    factory.buildClientHandler = { _ in api }
    let tempStore = MockTempUnblockStore()
    let spy = SpyDomainUnblockPolicyFactory()
    let stack = makeServerStack(
      connections: storage,
      clientFactory: factory,
      tempUnblockStore: tempStore,
      unblockPolicyFactory: spy
    )
    stack.unblocks.start()

    let outcomes = await stack.unblocks.unblock(domain: "x.com", duration: 300, scope: .all)
    #expect(outcomes[config.id] == .success(.added))

    // The entry no longer carries the record's token. The production v6 policy
    // would treat it as notOurs and leave it alone; the stub owns every entry.
    api.getDomainStub = .success(
      DomainEntry(id: 1, domain: "x.com", type: 0, comment: "foreign-comment", enabled: true))
    #expect(stack.lifecycle.deleteServer(id: config.id))
    await waitUntil { tempStore.removeTemporaryUnblocksCallCount == 1 }
    await waitUntil { api.closeCallCount == 1 }
    await settle()

    #expect(
      api.deleteDomainCallCount == 1,
      "the coordinator must use the policy made by the injected factory")
  }
}

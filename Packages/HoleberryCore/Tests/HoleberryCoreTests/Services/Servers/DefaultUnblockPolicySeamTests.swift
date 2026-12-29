import Foundation
import HoleberryCoreTestSupport
import Testing

@testable import HoleberryCore

@MainActor
@Suite("ServerLifecycleCoordinator default unblock policy")
struct DefaultUnblockPolicySeamTests {
  @Test(
    "The default seam picks the unblock policy by server version",
    arguments: [PiholeVersion.v5, .v6]
  )
  func defaultSeamPicksPolicyByVersion(version: PiholeVersion) async throws {
    let config = ServerConfig(label: "Home", url: "http://home.local", version: version)
    let api = MockPiholeAPI(id: config.id, url: config.url, version: version)
    api.addDomainStub = .success(.added)
    let storage = MockConnectionStore()
    storage.servers = [config]
    storage.credentials[config.id] = "secret"
    let factory = MockDNSClientFactory()
    factory.buildClientHandler = { _ in api }
    let tempStore = MockTempUnblockStore()
    let stack = makeServerStack(
      connections: storage,
      clientFactory: factory,
      tempUnblockStore: tempStore
    )
    stack.unblocks.start()

    let outcomes = await stack.unblocks.unblock(domain: "x.com", duration: 300, scope: .all)
    #expect(outcomes[config.id] == .success(.added))
    let record = try #require(tempStore.temporaryUnblocks[config.id]?.first)

    // The entry no longer carries the record's token. v5 trusts the record and
    // deletes it; v6 requires the comment to match and leaves it alone.
    api.getDomainStub = .success(
      DomainEntry(id: 1, domain: "x.com", type: 0, comment: "foreign-comment", enabled: true))
    #expect(stack.lifecycle.deleteServer(id: config.id))
    await waitUntil { tempStore.removeTemporaryUnblocksCallCount == 1 }
    await waitUntil { api.closeCallCount == 1 }
    await settle()

    #expect(
      api.deleteDomainCallCount == (version == .v5 ? 1 : 0),
      "v5 trusts the saved record; v6 requires the entry comment to match \(record.uuid)")
  }
}

import Foundation
import HoleberryCoreTestSupport
import Testing

@testable import HoleberryCore

@MainActor
@Suite("ServerLifecycleCoordinator temporary unblocks")
struct ServerLifecycleCoordinatorUnblockTests {
  private let config: ServerConfig
  private let api: MockPiholeAPI
  private let storage = MockConnectionStore()
  private let clientFactory = MockDNSClientFactory()
  private let tempStore = MockTempUnblockStore()
  private let sleepGate = CallGate()
  private let retryGate = CallGate()
  private let notificationCenter = NotificationCenter()

  init() {
    let config = ServerConfig(label: "Home", url: "http://home.local", version: .v6)
    self.config = config
    self.api = MockPiholeAPI(id: config.id, url: config.url, version: .v6)
    storage.servers = [config]
    storage.credentials[config.id] = "secret"
    clientFactory.buildClientHandler = { [api] _ in api }
  }

  private func makeStack(
    reachability: any NetworkReachabilityMonitoring = MockNetworkReachabilityMonitor(),
    start: Bool = false
  ) -> ServerStack {
    makeServerStack(
      connections: storage,
      clientFactory: clientFactory,
      reachability: reachability,
      tempUnblockStore: tempStore,
      unblockNotificationCenter: notificationCenter,
      unblockRetrySleep: { _ in await retryGate.wait() },
      unblockSleep: { _ in await sleepGate.wait() },
      start: start
    )
  }

  private func record(_ domain: String, uuid: String) -> TempUnblockRecord {
    TempUnblockRecord(domain: domain, uuid: uuid, startDateUTC: Date(), durationSeconds: 3600)
  }

  private func entry(for domain: String, uuid: String) -> DomainEntry {
    DomainEntry(id: 1, domain: domain, type: 0, comment: uuid, enabled: true)
  }

  /// Counts posted `domainUnblockExpired` notifications, with or without a payload.
  private final class PostedNotificationCountBox: @unchecked Sendable {
    var count = 0
  }

  @Test("Lifecycle start sends no requests with saved records, then unblocks.start reconciles")
  func lifecycleStartSendsNoRequestsWithSavedRecords() async {
    tempStore.temporaryUnblocks[config.id] = [record("saved.com", uuid: "uuid-saved")]
    let stack = makeStack()

    stack.lifecycle.start()
    await settle()

    #expect(api.getDomainsCallCount == 0, "lifecycle.start must not touch the network")
    #expect(api.getDomainCallCount == 0)
    #expect(api.addDomainCallCount == 0)
    #expect(api.deleteDomainCallCount == 0)

    stack.unblocks.start()
    await waitUntil { api.getDomainsCallCount == 1 }
    #expect(api.getDomainsCallCount == 1, "unblocks.start restores and reconciles saved records")
  }

  @Test("closeAll stops coordinators and keeps stored records")
  func closeAllStopsCoordinatorsAndKeepsRecords() async throws {
    let stack = makeStack()
    stack.lifecycle.start()
    stack.unblocks.start()
    _ = await stack.unblocks.unblock(domain: "close.com", duration: 300)
    await waitUntil { sleepGate.waitingCount == 1 }

    await stack.lifecycle.closeAll()
    sleepGate.releaseAll()
    await settle()

    #expect(api.deleteDomainCallCount == 0, "a stopped coordinator must not remove the domain")
    #expect(tempStore.removeTemporaryUnblocksCallCount == 0, "close keeps the records")
    #expect(tempStore.temporaryUnblocks[config.id]?.contains { $0.domain == "close.com" } == true)
    #expect(api.closeCallCount == 1, "the connection closes exactly once")
  }

  @Test("Deleting a server reverts active temporary unblocks once, without notifying")
  func deleteRevertsActiveTemporaryUnblocksOnce() async {
    let records = [record("a.com", uuid: "uuid-a"), record("b.com", uuid: "uuid-b")]
    tempStore.temporaryUnblocks[config.id] = records
    api.getDomainsStub = .success(records.map { entry(for: $0.domain, uuid: $0.uuid) })
    var lookups: [String: Int] = [:]
    var deletes: [String: Int] = [:]
    api.getDomainHandler = { domain in
      lookups[domain, default: 0] += 1
      guard let record = records.first(where: { $0.domain == domain }) else { return nil }
      return self.entry(for: record.domain, uuid: record.uuid)
    }
    api.deleteDomainHandler = { domain, _ in
      deletes[domain, default: 0] += 1
      if domain == "b.com" { throw ServerError.network("offline") }
    }
    let posted = PostedNotificationCountBox()
    let observer = notificationCenter.addObserver(
      forName: .domainUnblockExpired, object: nil, queue: nil
    ) { _ in
      posted.count += 1
    }
    defer {
      notificationCenter.removeObserver(observer)
      sleepGate.releaseAll()
    }

    let stack = makeStack()
    stack.lifecycle.start()
    stack.unblocks.start()
    await waitUntil { api.getDomainsCallCount == 1 }

    #expect(stack.lifecycle.deleteServer(id: config.id))
    await waitUntil { tempStore.removeTemporaryUnblocksCallCount == 1 }
    await waitUntil { api.closeCallCount == 1 }
    await settle()

    #expect(lookups == ["a.com": 1, "b.com": 1], "each record gets exactly one lookup")
    #expect(deletes == ["a.com": 1, "b.com": 1], "a failed delete must not be retried")
    #expect(tempStore.removeTemporaryUnblocksLastServerID == config.id)
    // swiftlint:disable:next empty_count
    #expect(posted.count == 0, "a revert on delete must not post domainUnblockExpired")
  }

  @Test("Deleting a configured server without a handle forgets its records")
  func deleteServerWithoutHandleForgetsRecords() async {
    let bad = ServerConfig(label: "Bad", url: "not a url", version: .v6)
    storage.servers = [bad]
    tempStore.temporaryUnblocks[bad.id] = [record("bad.com", uuid: "uuid-bad")]
    let stack = makeStack()
    stack.lifecycle.start()
    #expect(stack.registry.handle(for: bad.id) == nil)

    #expect(stack.lifecycle.deleteServer(id: bad.id))
    await settle()

    #expect(tempStore.removeTemporaryUnblocksCallCount == 1)
    #expect(tempStore.removeTemporaryUnblocksLastServerID == bad.id)
    #expect(clientFactory.buildClientCallCount == 0, "an invalid URL builds no client")
    #expect(api.getDomainCallCount == 0)
    #expect(api.deleteDomainCallCount == 0)
  }

  @Test("A swap keeps the coordinator and its timer fires against the new client")
  func swapDoesNotTouchCoordinator() async throws {
    let stack = makeStack()
    stack.lifecycle.start()
    stack.unblocks.start()
    _ = await stack.unblocks.unblock(domain: "timer.com", duration: 300)
    let record = try #require(tempStore.temporaryUnblocks[config.id]?.first)
    let handle = try #require(stack.registry.handle(for: config.id))
    await waitUntil { sleepGate.waitingCount == 1 }

    let newAPI = MockPiholeAPI(id: config.id, url: "http://new.local", version: .v6)
    newAPI.getDomainHandler = { domain in self.entry(for: domain, uuid: record.uuid) }
    clientFactory.buildClientHandler = { _ in newAPI }
    defer { sleepGate.releaseAll() }

    #expect(
      stack.lifecycle.updateServer(
        id: config.id, label: "Home", url: "http://new.local", credential: nil))

    #expect(stack.registry.handle(for: config.id)?.unblocks === handle.unblocks)
    #expect(stack.registry.handle(for: config.id)?.connection === handle.connection)
    #expect(tempStore.temporaryUnblocks[config.id] == [record], "the swap leaves the records alone")

    sleepGate.releaseFirst()
    await waitUntil { newAPI.deleteDomainCallCount == 1 }
    await settle()

    #expect(api.getDomainCallCount == 0, "the timer must fire on the new client")
    #expect(api.deleteDomainCallCount == 0)
    #expect(newAPI.getDomainCallCount == 1)
  }

  @Test("Deleting after a swap reverts on the new client only")
  func deleteAfterSwapRevertsOnNewClient() async throws {
    let stack = makeStack()
    stack.lifecycle.start()
    stack.unblocks.start()
    _ = await stack.unblocks.unblock(domain: "swap.com", duration: 300)
    let record = try #require(tempStore.temporaryUnblocks[config.id]?.first)
    await waitUntil { sleepGate.waitingCount == 1 }

    let newAPI = MockPiholeAPI(id: config.id, url: "http://new.local", version: .v6)
    newAPI.getDomainHandler = { domain in self.entry(for: domain, uuid: record.uuid) }
    clientFactory.buildClientHandler = { _ in newAPI }
    defer { sleepGate.releaseAll() }
    #expect(
      stack.lifecycle.updateServer(
        id: config.id, label: "Home", url: "http://new.local", credential: nil))

    #expect(stack.lifecycle.deleteServer(id: config.id))
    await waitUntil { tempStore.removeTemporaryUnblocksCallCount == 1 }
    await waitUntil { newAPI.closeCallCount == 1 }
    await settle()

    #expect(newAPI.getDomainCallCount == 1)
    #expect(newAPI.deleteDomainCallCount == 1)
    #expect(api.getDomainCallCount == 0, "the revert must not reach the retired client")
    #expect(api.deleteDomainCallCount == 0)
  }

  @Test("the lifecycle passes its network monitor to each unblock coordinator")
  func lifecyclePassesNetworkMonitorToUnblockCoordinator() {
    let monitor = MockNetworkReachabilityMonitor()
    let stack = makeStack(reachability: monitor, start: true)

    let handle = stack.registry.handle(for: config.id)
    #expect(handle?.unblocks.reachability === monitor)
  }

  @Test("A server added at runtime has a started coordinator")
  func addedServerCoordinatorIsStarted() async throws {
    storage.servers = []
    let stack = makeStack()
    stack.lifecycle.start()

    try await stack.lifecycle.addServer(label: "New", url: "http://new.local", credential: "secret")
    let added = try #require(stack.registry.servers.first)
    let handle = try #require(stack.registry.handle(for: added.id))
    #expect(handle.unblocks.started)
    api.getDomainHandler = { domain in
      DomainEntry(id: 1, domain: domain, type: 0, comment: nil, enabled: true)
    }

    let outcomes = await stack.unblocks.unblock(domain: "added.com", duration: 60)
    #expect(outcomes[added.id] == .success(.added))
    let record = try #require(tempStore.temporaryUnblocks[added.id]?.first)
    api.getDomainHandler = { domain in self.entry(for: domain, uuid: record.uuid) }
    await waitUntil { sleepGate.waitingCount == 1 }

    sleepGate.releaseAll()
    await waitUntil { api.deleteDomainCallCount == 1 }
    #expect(api.deleteDomainLastDomain == "added.com")
  }

  @Test("A repaired handle-less server starts its coordinator with saved records")
  func attachedServerCoordinatorIsStartedWithSavedRecords() async {
    let bad = ServerConfig(label: "Broken", url: "not a url", version: .v6)
    storage.servers = [bad]
    tempStore.temporaryUnblocks[bad.id] = [record("restore.com", uuid: "uuid-restore")]
    let stack = makeStack()
    stack.lifecycle.start()
    #expect(stack.registry.handle(for: bad.id) == nil)

    #expect(
      stack.lifecycle.updateServer(
        id: bad.id, label: "Broken", url: "http://ok.local", credential: nil))
    await waitUntil { api.getDomainsCallCount == 1 }

    #expect(api.getDomainsCallCount == 1, "the attached coordinator restores and reconciles")
    #expect(stack.registry.handle(for: bad.id) != nil)
  }

  @Test("Starting the unblock service twice reconciles once")
  func domainUnblockServiceStartIsIdempotent() async {
    tempStore.temporaryUnblocks[config.id] = [record("saved.com", uuid: "uuid-saved")]
    let stack = makeStack()
    stack.lifecycle.start()

    stack.unblocks.start()
    stack.unblocks.start()
    await waitUntil { api.getDomainsCallCount == 1 }
    await settle()

    #expect(api.getDomainsCallCount == 1, "a second start must not reconcile again")
  }
}

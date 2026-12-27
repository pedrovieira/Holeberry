import Foundation
import HoleberryCoreTestSupport
import Testing

@testable import HoleberryCore

@MainActor
@Suite("DomainUnblockCoordinator revert on delete")
struct DomainUnblockCoordinatorRevertTests {
  /// Thread-safe box for capturing posted notification payloads in tests.
  private final class PostedDomainsBox: @unchecked Sendable {
    var domains: [String] = []
  }

  /// Records the store's save count at the moment records are removed, so a
  /// test can prove that no work wrote records after the delete.
  @MainActor
  private final class RemovalRecordingStore: TempUnblockStoring {
    let mock: MockTempUnblockStore
    private(set) var saveCountAtRemoval: Int?

    init(mock: MockTempUnblockStore) {
      self.mock = mock
    }

    func loadTemporaryUnblocks(for serverID: UUID) -> [TempUnblockRecord] {
      mock.loadTemporaryUnblocks(for: serverID)
    }

    func saveTemporaryUnblocks(_ records: [TempUnblockRecord], for serverID: UUID) {
      mock.saveTemporaryUnblocks(records, for: serverID)
    }

    func removeTemporaryUnblocks(for serverID: UUID) {
      saveCountAtRemoval = mock.saveTemporaryUnblocksCallCount
      mock.removeTemporaryUnblocks(for: serverID)
    }
  }

  private func makeCoordinator(
    service: MockPiholeAPI,
    version: PiholeVersion,
    store: any TempUnblockStoring,
    notificationCenter: NotificationCenter = .default,
    retrySleep: @escaping @Sendable (Duration) async throws -> Void = { _ in },
    sleep: @escaping (TimeInterval) async throws -> Void = { _ in }
  ) -> DomainUnblockCoordinator {
    DomainUnblockCoordinator(
      serverID: service.id,
      connection: ServerConnection(client: service),
      store: store,
      policy: ConcreteDomainUnblockPolicyFactory().makePolicy(for: .pihole(version)),
      notificationCenter: notificationCenter,
      retrySleep: retrySleep,
      sleep: sleep
    )
  }

  private func makeStartedCoordinator(
    service: MockPiholeAPI,
    version: PiholeVersion,
    store: any TempUnblockStoring,
    notificationCenter: NotificationCenter = .default,
    retrySleep: @escaping @Sendable (Duration) async throws -> Void = { _ in },
    sleep: @escaping (TimeInterval) async throws -> Void = { _ in }
  ) -> DomainUnblockCoordinator {
    let coordinator = makeCoordinator(
      service: service,
      version: version,
      store: store,
      notificationCenter: notificationCenter,
      retrySleep: retrySleep,
      sleep: sleep
    )
    coordinator.start()
    return coordinator
  }

  private func record(_ domain: String, uuid: String) -> TempUnblockRecord {
    TempUnblockRecord(domain: domain, uuid: uuid, startDateUTC: Date(), durationSeconds: 3600)
  }

  @Test("delete reverts each active temporary unblock once without retrying or notifying")
  func deleteRevertsActiveTemporaryUnblocksOnce() async throws {
    let mock = MockPiholeAPI(version: .v6)
    let store = MockTempUnblockStore()
    var entries: [String: DomainEntry] = [:]
    var lookups: [String: Int] = [:]
    var deletes: [String: Int] = [:]
    mock.addDomainHandler = { domain, _, comment in
      entries[domain] = DomainEntry(id: 1, domain: domain, type: 0, comment: comment, enabled: true)
      return .added
    }
    mock.getDomainHandler = { domain in
      lookups[domain, default: 0] += 1
      return entries[domain]
    }
    mock.deleteDomainHandler = { domain, _ in
      deletes[domain, default: 0] += 1
      if domain == "b.com" { throw ServerError.network("offline") }
      entries[domain] = nil
    }
    let sleepGate = CallGate()
    let center = NotificationCenter()
    let posted = PostedDomainsBox()
    let token = center.addObserver(forName: .domainUnblockExpired, object: nil, queue: nil) { notification in
      if let domain = notification.userInfo?["domain"] as? String {
        posted.domains.append(domain)
      }
    }
    defer {
      center.removeObserver(token)
      sleepGate.releaseAll()
    }

    let coordinator = makeStartedCoordinator(
      service: mock,
      version: mock.version,
      store: store,
      notificationCenter: center,
      sleep: { _ in await sleepGate.wait() })
    #expect(try await coordinator.unblockDomain("a.com", duration: 300) == .added)
    #expect(try await coordinator.unblockDomain("b.com", duration: 300) == .added)
    await waitUntil { sleepGate.waitingCount == 2 }

    await coordinator.revertAndForget()
    sleepGate.releaseAll()
    await settle()

    #expect(lookups == ["a.com": 1, "b.com": 1], "each record gets exactly one lookup")
    #expect(deletes == ["a.com": 1, "b.com": 1], "a failed delete must not be retried")
    #expect(store.removeTemporaryUnblocksCallCount == 1)
    #expect(store.removeTemporaryUnblocksLastServerID == mock.id)
    #expect(posted.domains.isEmpty, "a revert on delete must not post domainUnblockExpired")
    #expect(store.temporaryUnblocks[mock.id] == nil)
  }

  @Test("delete revert respects v6 ownership and only forgets someone else's entry")
  func deleteRevertRespectsV6Ownership() async {
    let mock = MockPiholeAPI(version: .v6)
    let store = MockTempUnblockStore()
    store.temporaryUnblocks[mock.id] = [record("someone-else.com", uuid: "ours")]
    mock.getDomainHandler = { domain in
      DomainEntry(id: 1, domain: domain, type: 0, comment: "someone else", enabled: true)
    }
    let coordinator = makeCoordinator(service: mock, version: mock.version, store: store)

    await coordinator.revertAndForget()

    #expect(mock.deleteDomainCallCount == 0, "a v6 entry with another comment is not ours to delete")
    #expect(store.removeTemporaryUnblocksCallCount == 1)
    #expect(store.temporaryUnblocks[mock.id] == nil)
  }

  @Test("delete revert includes an unblock that is still in flight")
  func deleteRevertIncludesInFlightUnblock() async throws {
    let mock = MockPiholeAPI(version: .v6)
    let store = MockTempUnblockStore()
    let addGate = CallGate()
    mock.addDomainHandler = { _, _, _ in
      await addGate.wait()
      return .added
    }
    mock.getDomainHandler = { [weak mock] domain in
      DomainEntry(id: 1, domain: domain, type: 0, comment: mock?.addDomainLastComment, enabled: true)
    }
    let coordinator = makeStartedCoordinator(service: mock, version: mock.version, store: store)
    defer { addGate.releaseAll() }

    let unblock = Task { try await coordinator.unblockDomain("b.com", duration: 300) }
    await waitUntil { addGate.waitingCount == 1 }

    var finished = false
    let revert = Task {
      await coordinator.revertAndForget()
      finished = true
    }
    await settle()
    #expect(!finished, "the revert must wait for the in-flight unblock")
    #expect(mock.deleteDomainCallCount == 0)

    addGate.releaseAll()
    #expect(try await unblock.value == .added)
    await revert.value
    await settle()

    #expect(mock.deleteDomainCallCount == 1)
    #expect(mock.deleteDomainLastDomain == "b.com")
    #expect(store.temporaryUnblocks[mock.id] == nil)
  }

  @Test("delete revert waits for an unblock in retry backoff and saves nothing after forgetting")
  func deleteRevertWaitsForUnblockInRetryBackoff() async throws {
    let mock = MockPiholeAPI(version: .v6)
    let backing = MockTempUnblockStore()
    let store = RemovalRecordingStore(mock: backing)
    let retryGate = CallGate()
    var entries: [String: DomainEntry] = [:]
    var addAttempts = 0
    mock.addDomainHandler = { domain, _, comment in
      addAttempts += 1
      if addAttempts == 1 { throw ServerError.network("offline") }
      entries[domain] = DomainEntry(id: 1, domain: domain, type: 0, comment: comment, enabled: true)
      return .added
    }
    mock.getDomainHandler = { entries[$0] }
    let coordinator = makeStartedCoordinator(
      service: mock,
      version: mock.version,
      store: store,
      retrySleep: { _ in await retryGate.wait() })
    defer { retryGate.releaseAll() }

    let unblock = Task { try await coordinator.unblockDomain("retry.com", duration: 300) }
    await waitUntil { retryGate.waitingCount == 1 }

    var finished = false
    let revert = Task {
      await coordinator.revertAndForget()
      finished = true
    }
    await settle()
    #expect(!finished, "the revert must wait for the remaining retry attempts")

    retryGate.releaseAll()
    #expect(try await unblock.value == .added)
    await revert.value
    await settle()

    let saveCountAtRemoval = try #require(store.saveCountAtRemoval)
    #expect(mock.addDomainCallCount == 2, "the in-flight call keeps its retry")
    #expect(mock.deleteDomainCallCount == 1, "the finished record is reverted once")
    #expect(mock.deleteDomainLastDomain == "retry.com")
    #expect(
      backing.saveTemporaryUnblocksCallCount == saveCountAtRemoval,
      "no record write may happen after removeTemporaryUnblocks")
    #expect(backing.temporaryUnblocks[mock.id] == nil)
  }

  @Test("delete revert waits for a running reconcile and saves nothing after forgetting")
  func deleteRevertWaitsForRunningReconcile() async throws {
    let mock = MockPiholeAPI(version: .v5)
    let backing = MockTempUnblockStore()
    let store = RemovalRecordingStore(mock: backing)
    backing.temporaryUnblocks[mock.id] = [record("gone.com", uuid: "uuid-gone")]
    let readGate = CallGate()
    mock.getDomainsHandler = { _ in
      await readGate.wait()
      return []
    }
    let coordinator = makeStartedCoordinator(service: mock, version: mock.version, store: store)
    defer { readGate.releaseAll() }
    await waitUntil { readGate.waitingCount == 1 }

    var finished = false
    let revert = Task {
      await coordinator.revertAndForget()
      finished = true
    }
    await settle()
    #expect(!finished, "the revert must wait for the running reconcile")

    readGate.releaseAll()
    await revert.value
    await settle()

    let saveCountAtRemoval = try #require(store.saveCountAtRemoval)
    #expect(
      backing.saveTemporaryUnblocksCallCount == saveCountAtRemoval,
      "the reconcile must save before the records key is removed")
    #expect(backing.temporaryUnblocks[mock.id] == nil)
    #expect(mock.deleteDomainCallCount == 0, "a reconcile that dropped the record leaves nothing to revert")
    #expect(mock.getDomainCallCount == 0)
  }

  @Test("delete revert of a never-started coordinator reads the stored records")
  func deleteRevertOfNeverStartedCoordinatorReadsStore() async {
    let mock = MockPiholeAPI(version: .v5)
    let store = MockTempUnblockStore()
    store.temporaryUnblocks[mock.id] = [
      record("one.com", uuid: "uuid-one"),
      record("two.com", uuid: "uuid-two")
    ]
    var lookups: [String: Int] = [:]
    var deletes: [String: Int] = [:]
    mock.getDomainHandler = { domain in
      lookups[domain, default: 0] += 1
      return DomainEntry(id: 1, domain: domain, type: 0, comment: nil, enabled: true)
    }
    mock.deleteDomainHandler = { domain, _ in
      deletes[domain, default: 0] += 1
    }
    let coordinator = makeCoordinator(service: mock, version: mock.version, store: store)

    await coordinator.revertAndForget()

    #expect(lookups == ["one.com": 1, "two.com": 1])
    #expect(deletes == ["one.com": 1, "two.com": 1])
    #expect(store.removeTemporaryUnblocksCallCount == 1)
    #expect(store.temporaryUnblocks[mock.id] == nil)
  }

  @Test("delete revert forgets the records even when the server is unreachable")
  func deleteRevertWhenUnreachableStillForgets() async {
    let mock = MockPiholeAPI(version: .v5)
    let store = MockTempUnblockStore()
    store.temporaryUnblocks[mock.id] = [record("offline.com", uuid: "uuid-offline")]
    mock.getDomainStub = .failure(ServerError.network("offline"))
    let sleepGate = CallGate()
    let coordinator = makeCoordinator(
      service: mock, version: mock.version, store: store, sleep: { _ in await sleepGate.wait() })
    defer { sleepGate.releaseAll() }

    await coordinator.revertAndForget()

    #expect(store.removeTemporaryUnblocksCallCount == 1)
    let lookupsAfterRevert = mock.getDomainCallCount
    #expect(lookupsAfterRevert == 1, "the revert must try the lookup once")
    sleepGate.releaseAll()
    await settle()

    #expect(mock.getDomainCallCount == lookupsAfterRevert, "an unreachable server must not be retried")
    #expect(mock.deleteDomainCallCount == 0)
    #expect(store.temporaryUnblocks[mock.id] == nil)
  }
}

import Defaults
import Foundation
import HoleberryCoreTestSupport
import Testing

@testable import HoleberryCore

// swiftlint:disable type_name

@MainActor
@Suite("TemporaryUnblockPiholeServiceDecorator")
struct TemporaryUnblockPiholeServiceDecoratorTests {
  private func makeDecorator(
    service: any PiholeAPIProviding,
    suite: UserDefaults = TestDefaults.makeSuite()
  ) -> TemporaryUnblockPiholeServiceDecorator {
    TemporaryUnblockPiholeServiceDecorator(
      service: service, storage: makeTestTempUnblockStore(suite: suite), retrySleep: { _ in }, sleep: { _ in })
  }

  /// Like `makeDecorator`, but real-world durations (≥10s) park for the whole
  /// test so scheduled records can be observed before any expiry side effect.
  private func makeParkingDecorator(
    service: any PiholeAPIProviding,
    suite: UserDefaults = TestDefaults.makeSuite()
  ) -> TemporaryUnblockPiholeServiceDecorator {
    TemporaryUnblockPiholeServiceDecorator(
      service: service, storage: makeTestTempUnblockStore(suite: suite), retrySleep: { _ in },
      sleep: { duration in
        if duration < 10 { return }
        try await Task.sleep(nanoseconds: UInt64(60000 * 1_000_000))
      })
  }

  /// Polls `condition` until it holds or `timeout` elapses. Async side effects
  /// (init reconciliation, expiry tasks) run on the main actor and can be
  /// delayed under parallel test load, so fixed sleeps are unreliable.
  private func eventually(
    _ condition: @MainActor () -> Bool,
    // Wall-clock headroom: retry backoffs and expiry timers must fit even on
    // slow CI runners (locally 2s was enough, CI routinely misses it).
    timeout: Duration = .seconds(10)
  ) async -> Bool {
    let clock = ContinuousClock()
    let deadline = clock.now.advanced(by: timeout)
    while clock.now < deadline {
      if condition() { return true }
      try? await Task.sleep(nanoseconds: UInt64(10 * 1_000_000))
    }
    return condition()
  }

  // MARK: - unblockDomain (temporary)

  @Test("Temporary unblock adds with a tracking comment")
  func unblockDomainAddsTrackingComment() async throws {
    let mock = MockPiholeAPI()
    mock.addDomainStub = .success(.added)
    let suite = TestDefaults.makeSuite()
    let decorator = makeParkingDecorator(service: mock, suite: suite)

    try await decorator.unblockDomain("doubleclick.net", duration: 300)

    #expect(mock.addDomainCallCount == 1, "Should call addDomain on the wrapped service")
    #expect(mock.addDomainLastDomain == "doubleclick.net")
    #expect(mock.addDomainLastList == .allow)
    #expect(
      mock.addDomainLastComment?.hasPrefix("via holeberryapp.com / ") ?? false,
      "Comment should have holeberryapp prefix"
    )
    #expect(Defaults[.tempUnblocks(for: mock.id, suite: suite)].count == 1)
  }

  // MARK: - unblockDomain (permanent)

  @Test(
    "Permanent unblock does not track fresh or existing entries", arguments: [DomainAddOutcome.added, .alreadyPresent])
  func unblockDomainPermanentNoTracking(outcome: DomainAddOutcome) async throws {
    let mock = MockPiholeAPI()
    mock.addDomainStub = .success(outcome)
    let suite = TestDefaults.makeSuite()
    let decorator = makeDecorator(service: mock, suite: suite)

    try await decorator.unblockDomain("permanent.com", duration: nil)

    #expect(mock.addDomainCallCount == 1)
    #expect(mock.addDomainLastComment == "via holeberryapp.com", "Permanent unblock should have standard comment")
    #expect(Defaults[.tempUnblocks(for: mock.id, suite: suite)].isEmpty)
  }

  // MARK: - Auto-expiry

  @Test("Auto-expiry removes record")
  func autoExpiryRemovesRecord() async throws {
    let mock = MockPiholeAPI()
    mock.getDomainHandler = { [weak mock] domain in
      DomainEntry(id: 1, domain: domain, type: 0, comment: mock?.addDomainLastComment)
    }
    mock.addDomainStub = .success(.added)
    mock.deleteDomainStub = .success(())

    let decorator = makeDecorator(service: mock)
    try await decorator.unblockDomain("test.com", duration: 0.5)

    // Wait for expiry
    #expect(await eventually { mock.deleteDomainCallCount == 1 }, "Should delete domain after expiry")
  }

  @Test("Auto-expiry failure marks pending")
  func autoExpiryFailureMarksPending() async throws {
    let mock = MockPiholeAPI()
    mock.getDomainHandler = { [weak mock] domain in
      DomainEntry(id: 1, domain: domain, type: 0, comment: mock?.addDomainLastComment)
    }
    mock.addDomainStub = .success(.added)
    mock.deleteDomainStub = .failure(PiholeError.server(500, "Overloaded"))

    // Expiry delay (the record duration, 0.5s) returns immediately; retry
    // backoffs (≥10s, from backoffIntervals) are elongated so the retry never
    // fires during the test.
    let decorator = TemporaryUnblockPiholeServiceDecorator(
      service: mock,
      storage: makeTestTempUnblockStore(suite: TestDefaults.makeSuite()),
      sleep: { duration in
        if duration < 10 { return }
        try await Task.sleep(nanoseconds: UInt64(60000 * 1_000_000))
      })
    try await decorator.unblockDomain("test.com", duration: 0.5)

    #expect(await eventually { mock.deleteDomainCallCount == 1 }, "Expiry should attempt deletion once")
  }

  // MARK: - Retry

  /// Lets the test deterministically release a parked retry backoff.
  private final class RetryGate: @unchecked Sendable {
    var isOpen = false
  }

  @Test("Retry succeeds after transient expiry failure")
  func retrySucceedsAfterTransientFailure() async throws {
    let mock = MockPiholeAPI()
    mock.getDomainHandler = { [weak mock] domain in
      DomainEntry(id: 1, domain: domain, type: 0, comment: mock?.addDomainLastComment)
    }
    mock.addDomainStub = .success(.added)
    mock.deleteDomainStub = .failure(PiholeError.server(500, "Overloaded"))

    let suite = TestDefaults.makeSuite()
    let gate = RetryGate()
    let decorator = TemporaryUnblockPiholeServiceDecorator(
      service: mock,
      storage: makeTestTempUnblockStore(suite: suite),
      sleep: { duration in
        // Expiry delay (0.5s) returns immediately; every retry backoff parks on
        // the gate so the test can swap the stub before the retry runs.
        if duration < 10 { return }
        while !gate.isOpen {
          try await Task.sleep(nanoseconds: UInt64(10 * 1_000_000))
        }
      })
    try await decorator.unblockDomain("test.com", duration: 0.5)

    // First expiry delete attempt fails…
    #expect(await eventually { mock.deleteDomainCallCount >= 1 })
    // …then the retry succeeds and the record is cleaned up
    mock.deleteDomainStub = .success(())
    gate.isOpen = true
    #expect(await eventually { mock.deleteDomainCallCount >= 2 })
    #expect(
      Defaults[.tempUnblocks(for: mock.id, suite: suite)].isEmpty,
      "Record should be removed after successful retry"
    )
  }

  @Test("Retry failures keep retrying with growing count")
  func retryPersistentFailure() async throws {
    let mock = MockPiholeAPI()
    mock.getDomainHandler = { [weak mock] domain in
      DomainEntry(id: 1, domain: domain, type: 0, comment: mock?.addDomainLastComment)
    }
    mock.addDomainStub = .success(.added)
    mock.deleteDomainStub = .failure(PiholeError.server(500, "Overloaded"))

    let suite = TestDefaults.makeSuite()
    var sleeps = 0
    let decorator = TemporaryUnblockPiholeServiceDecorator(
      service: mock,
      storage: makeTestTempUnblockStore(suite: suite),
      sleep: { duration in
        sleeps += 1
        // Expiry + first two backoffs are instant; the third backoff stalls
        if duration < 10 || sleeps <= 3 { return }
        try await Task.sleep(nanoseconds: UInt64(60000 * 1_000_000))
      })
    try await decorator.unblockDomain("test.com", duration: 0.5)

    // Expiry attempt + two retries (each failing) = 3 delete attempts
    #expect(await eventually { mock.deleteDomainCallCount == 3 })
    let record = Defaults[.tempUnblocks(for: mock.id, suite: suite)].first
    #expect(record?.pendingRemoval == true, "Record should stay pending while retries fail")
    #expect(record?.retryCount == 3)
  }

  @Test("Retry with unknown error removes record")
  func retryUnknownErrorRemovesRecord() async throws {
    let mock = MockPiholeAPI()
    mock.getDomainHandler = { [weak mock] domain in
      DomainEntry(id: 1, domain: domain, type: 0, comment: mock?.addDomainLastComment)
    }
    mock.addDomainStub = .success(.added)
    mock.deleteDomainStub = .failure(PiholeError.server(500, "Overloaded"))

    let suite = TestDefaults.makeSuite()
    let gate = RetryGate()
    let decorator = TemporaryUnblockPiholeServiceDecorator(
      service: mock,
      storage: makeTestTempUnblockStore(suite: suite),
      sleep: { duration in
        if duration < 10 { return }
        while !gate.isOpen {
          try await Task.sleep(nanoseconds: UInt64(10 * 1_000_000))
        }
      })
    try await decorator.unblockDomain("test.com", duration: 0.5)

    #expect(await eventually { mock.deleteDomainCallCount >= 1 })
    mock.deleteDomainStub = .failure(PiholeError.unknown("Domain not found"))
    gate.isOpen = true
    #expect(await eventually { mock.deleteDomainCallCount >= 2 })
    #expect(
      Defaults[.tempUnblocks(for: mock.id, suite: suite)].isEmpty,
      "Unknown error should drop the record without further retries"
    )
  }

  // MARK: - Expiry notifications

  /// Thread-safe box for capturing posted notification payloads in tests.
  private final class PostedDomainsBox: @unchecked Sendable {
    var domains: [String] = []
  }

  /// State captured when a follow-up user call enters the wrapped client. The
  /// expiry task has already returned by then; the follow-up call's own writes
  /// have not happened yet.
  private final class ExpiryStateSnapshot: @unchecked Sendable {
    var secondDeleteEntered = false
    var postedDomains: [String] = []
    var saveCallCount = 0
    var storedRecords: [TempUnblockRecord] = []
  }

  @Test("Auto-expiry posts domainUnblockExpired")
  func autoExpiryPostsNotification() async throws {
    let mock = MockPiholeAPI()
    mock.getDomainHandler = { [weak mock] domain in
      DomainEntry(id: 1, domain: domain, type: 0, comment: mock?.addDomainLastComment)
    }
    mock.addDomainStub = .success(.added)
    mock.deleteDomainStub = .success(())

    let center = NotificationCenter()
    let posted = PostedDomainsBox()
    let token = center.addObserver(forName: .domainUnblockExpired, object: nil, queue: nil) { notification in
      if let domain = notification.userInfo?["domain"] as? String {
        posted.domains.append(domain)
      }
    }
    defer { center.removeObserver(token) }

    let decorator = TemporaryUnblockPiholeServiceDecorator(
      service: mock,
      storage: makeTestTempUnblockStore(suite: TestDefaults.makeSuite()),
      notificationCenter: center, sleep: { _ in })
    try await decorator.unblockDomain("notify-expiry.com", duration: 0.5)

    #expect(
      await eventually { posted.domains.contains("notify-expiry.com") },
      "Expiry should post .domainUnblockExpired with the domain"
    )
  }

  @Test("Manual deleteDomain does not post domainUnblockExpired")
  func manualDeleteDoesNotPostExpiryNotification() async throws {
    let mock = MockPiholeAPI()
    mock.addDomainStub = .success(.added)
    mock.deleteDomainStub = .success(())

    let suite = TestDefaults.makeSuite()
    let center = NotificationCenter()
    let posted = PostedDomainsBox()
    let token = center.addObserver(forName: .domainUnblockExpired, object: nil, queue: nil) { notification in
      if let domain = notification.userInfo?["domain"] as? String {
        posted.domains.append(domain)
      }
    }
    defer { center.removeObserver(token) }

    // Long duration with an elongated sleep so the expiry task never fires
    // during the test — the removal below is the user's own action.
    let decorator = TemporaryUnblockPiholeServiceDecorator(
      service: mock,
      storage: makeTestTempUnblockStore(suite: suite),
      notificationCenter: center,
      sleep: { duration in
        if duration < 10 { return }
        try await Task.sleep(nanoseconds: UInt64(60000 * 1_000_000))
      })
    try await decorator.unblockDomain("manual-delete.com", duration: 3600)
    try await decorator.deleteDomain("manual-delete.com", from: .allow)

    #expect(
      Defaults[.tempUnblocks(for: mock.id, suite: suite)].isEmpty,
      "Manual removal should drop the record"
    )
    #expect(posted.domains.isEmpty, "Manual removal should not post .domainUnblockExpired")
  }

  // MARK: - Passthrough

  @Test("addDomain passes through")
  func addDomainPassesThrough() async throws {
    let mock = MockPiholeAPI()
    mock.addDomainStub = .success(.alreadyPresent)
    let decorator = makeDecorator(service: mock)

    let outcome = try await decorator.addDomain("passthrough.com", to: .allow, comment: "manual")

    #expect(mock.addDomainCallCount == 1)
    #expect(mock.addDomainLastComment == "manual")
    #expect(outcome == .alreadyPresent)
  }

  @Test("deleteDomain passes through")
  func deleteDomainPassesThrough() async throws {
    let mock = MockPiholeAPI()
    mock.deleteDomainStub = .success(())
    let decorator = makeDecorator(service: mock)

    try await decorator.deleteDomain("test.com", from: .deny)

    #expect(mock.deleteDomainCallCount == 1)
    #expect(mock.deleteDomainLastDomain == "test.com")
    #expect(mock.deleteDomainLastList == .deny)
  }

  @Test("deny deletion keeps the temp-unblock record")
  func deleteDenyEntryKeepsRecord() async throws {
    let mock = MockPiholeAPI()
    mock.getDomainsStub = .success([DomainEntry(id: 1, domain: "keepme.com", type: 0, comment: nil)])
    mock.deleteDomainStub = .success(())

    let suite = TestDefaults.makeSuite()
    Defaults[.tempUnblocks(for: mock.id, suite: suite)] = [
      TempUnblockRecord(domain: "keepme.com", uuid: "uuid-keep", startDateUTC: Date(), durationSeconds: 3600)
    ]
    let decorator = makeParkingDecorator(service: mock, suite: suite)

    try await decorator.deleteDomain("keepme.com", from: .deny)

    #expect(
      Defaults[.tempUnblocks(for: mock.id, suite: suite)].count == 1,
      "Only an allow deletion ends a temp unblock")
  }

  @Test("checkStatus passes through")
  func checkStatusPassesThrough() async throws {
    let mock = MockPiholeAPI()
    mock.checkStatusStub = .success(.enabled)
    let decorator = makeDecorator(service: mock)

    let status = try await decorator.checkStatus()

    #expect(mock.checkStatusCallCount == 1)
    #expect(status == .enabled)
  }

  @Test("verifyCredential passes through")
  func verifyCredentialPassesThrough() async throws {
    let mock = MockPiholeAPI()
    let decorator = makeDecorator(service: mock)

    try await decorator.verifyCredential()

    #expect(mock.verifyCredentialCallCount == 1)
  }

  @Test("getDomains(from:) passes through")
  func getDomainsPassesThrough() async throws {
    let mock = MockPiholeAPI()
    mock.getDomainsStub = .success([DomainEntry(id: 1, domain: "test.com", type: 0, comment: nil)])
    let decorator = makeDecorator(service: mock)

    let domains = try await decorator.getDomains(from: .deny)

    #expect(mock.getDomainsCallCount == 1)
    #expect(mock.getDomainsLastList == .deny)
    #expect(domains.map(\.domain) == ["test.com"])
  }

  @Test("getQuerySummary passes through")
  func getQuerySummaryPassesThrough() async throws {
    let mock = MockPiholeAPI()
    mock.getQuerySummaryStub = .success(QuerySummary(totalQueries: 100, totalBlocked: 10))
    let decorator = makeDecorator(service: mock)

    let summary = try await decorator.getQuerySummary()

    #expect(mock.getQuerySummaryCallCount == 1)
    #expect(summary.totalQueries == 100)
    #expect(summary.totalBlocked == 10)
  }

  @Test("updateGravity passes through")
  func updateGravityPassesThrough() async throws {
    let mock = MockPiholeAPI()
    let decorator = makeDecorator(service: mock)
    try await decorator.updateGravity()
    #expect(mock.updateGravityCallCount == 1)
  }

  @Test("setBlocking passes through")
  func setBlockingPassesThrough() async throws {
    let mock = MockPiholeAPI()
    mock.setBlockingStub = .success(())
    let decorator = makeDecorator(service: mock)

    try await decorator.setBlocking(enabled: false, duration: 300)

    #expect(mock.setBlockingCallCount == 1)
    #expect(mock.setBlockingLastEnabled == false)
    #expect(mock.setBlockingLastDuration == 300)
  }

  @Test("getRecentBlocked passes through")
  func getRecentBlockedPassesThrough() async throws {
    let mock = MockPiholeAPI()
    let interval = DateInterval(start: Date(), duration: 3600)
    let decorator = makeDecorator(service: mock)

    _ = try await decorator.getRecentBlocked(forClientIp: nil, interval: interval)

    #expect(mock.getRecentBlockedCallCount == 1)
  }

  @Test("close passes through")
  func closePassesThrough() async {
    let mock = MockPiholeAPI()
    let decorator = makeDecorator(service: mock)

    await decorator.close()

    #expect(mock.closeCallCount == 1)
  }

  @Test("close waits for a replaced client's pending close")
  func closeWaitsForPendingReplacedClientClose() async {
    let old = MockPiholeAPI()
    let new = MockPiholeAPI(id: old.id)
    let closeGate = CallGate()
    old.closeHandler = {
      await closeGate.wait()
    }
    let decorator = makeDecorator(service: old)

    decorator.replaceConnection(with: new)
    await waitUntil { old.closeCallCount == 1 }

    let closeReturned = CompletionFlag()
    let closeTask = Task { @MainActor in
      await decorator.close()
      closeReturned.isSet = true
    }
    await settle()
    #expect(
      closeReturned.isSet == false,
      "close must wait for the close already started for the replaced client")

    closeGate.releaseAll()
    await waitUntil { closeReturned.isSet }
    #expect(closeReturned.isSet)
    #expect(new.closeCallCount == 1)
  }

  @Test("a finished replaced-client close is forgotten")
  func finishedReplacedClientCloseIsForgotten() async {
    let old = MockPiholeAPI()
    let new = MockPiholeAPI(id: old.id)
    let decorator = makeDecorator(service: old)

    decorator.replaceConnection(with: new)
    await waitUntil { old.closeCallCount == 1 }
    await waitUntil { decorator.pendingCloseCount == 0 }
    #expect(decorator.pendingCloseCount == 0)
  }

  @Test("close stops a pending expiry and keeps the stored records")
  func closeStopsPendingExpiryAndKeepsRecords() async {
    let mock = MockPiholeAPI(version: .v5)
    mock.getDomainsStub = .success([DomainEntry(id: 1, domain: "tracker.com", type: 0, comment: nil)])
    mock.getDomainStub = .success(DomainEntry(id: 1, domain: "tracker.com", type: 0, comment: nil))
    let store = MockTempUnblockStore()
    let record = TempUnblockRecord(
      domain: "tracker.com", uuid: "uuid-close", startDateUTC: Date(), durationSeconds: 0.5)
    store.saveTemporaryUnblocks([record], for: mock.id)

    let gate = CallGate()
    let decorator = TemporaryUnblockPiholeServiceDecorator(
      service: mock, storage: store, sleep: { _ in await gate.wait() })
    await waitUntil { gate.waitingCount == 1 }

    await decorator.close()
    await decorator.close()
    let savesAfterClose = store.saveTemporaryUnblocksCallCount
    gate.releaseAll()
    await settle()

    #expect(mock.closeCallCount == 1, "repeated close is a no-op")
    #expect(mock.getDomainCallCount == 0, "a cancelled expiry must not probe the server")
    #expect(mock.deleteDomainCallCount == 0, "a cancelled expiry must not delete the domain")
    #expect(
      store.saveTemporaryUnblocksCallCount == savesAfterClose,
      "no record may be saved after close")
    #expect(
      store.loadTemporaryUnblocks(for: mock.id) == [record],
      "records stay in storage for the next launch")
  }

  @Test("close during reconciliation stops the record cleanup")
  func closeDuringReconciliationKeepsRecords() async {
    let mock = MockPiholeAPI(version: .v5)
    mock.getDomainsStub = .success([])
    let store = MockTempUnblockStore()
    let record = TempUnblockRecord(
      domain: "stale.com", uuid: "uuid-reconcile", startDateUTC: Date(), durationSeconds: 3600)
    store.saveTemporaryUnblocks([record], for: mock.id)

    let gate = CallGate()
    let decorator = TemporaryUnblockPiholeServiceDecorator(
      service: mock, storage: store, sleep: { _ in })
    mock.getDomainsHandler = { _ in
      await gate.wait()
      return []
    }
    await waitUntil { gate.waitingCount == 1 }

    await decorator.close()
    let savesAfterClose = store.saveTemporaryUnblocksCallCount
    gate.releaseAll()
    await settle()

    #expect(
      store.saveTemporaryUnblocksCallCount == savesAfterClose,
      "reconciliation must not save after close")
    #expect(
      store.loadTemporaryUnblocks(for: mock.id) == [record],
      "reconciliation must not drop records after close")
  }

  @Test("a user unblock that finishes after close still records its outcome")
  func unblockFinishingAfterCloseSavesRecord() async throws {
    let mock = MockPiholeAPI(version: .v5)
    let store = MockTempUnblockStore()
    let addGate = CallGate()
    let expiryGate = CallGate()
    mock.addDomainHandler = { _, _, _ in
      await addGate.wait()
      return .added
    }
    mock.getDomainStub = .success(
      DomainEntry(id: 1, domain: "late.com", type: 0, comment: "uuid-late"))
    mock.deleteDomainStub = .success(())
    let decorator = TemporaryUnblockPiholeServiceDecorator(
      service: mock, storage: store, sleep: { _ in await expiryGate.wait() })
    defer {
      addGate.releaseAll()
      expiryGate.releaseAll()
    }

    let unblock = Task { try await decorator.unblockDomain("late.com", duration: 300) }
    await waitUntil { addGate.waitingCount == 1 }

    await decorator.close()
    addGate.releaseAll()
    _ = try await unblock.value
    await settle()

    let saved = store.loadTemporaryUnblocks(for: mock.id)
    #expect(saved.map(\.domain) == ["late.com"], "the late unblock must save its record")
    #expect(expiryGate.waitingCount == 0, "close must not leave an expiry timer")
    expiryGate.releaseAll()
    await settle()
    #expect(mock.deleteDomainCallCount == 0, "no expiry may run after close")

    let restoredMock = MockPiholeAPI(id: mock.id, version: .v5)
    restoredMock.getDomainsStub = .success([
      DomainEntry(id: 1, domain: "late.com", type: 0, comment: saved.first?.uuid)
    ])
    restoredMock.getDomainStub = .success(
      DomainEntry(id: 1, domain: "late.com", type: 0, comment: saved.first?.uuid))
    restoredMock.deleteDomainStub = .success(())
    let restoredExpiryGate = CallGate()
    let restored = TemporaryUnblockPiholeServiceDecorator(
      service: restoredMock, storage: store, sleep: { _ in await restoredExpiryGate.wait() })
    await waitUntil { restoredMock.getDomainsCallCount == 1 }
    #expect(
      store.loadTemporaryUnblocks(for: mock.id).map(\.domain) == ["late.com"],
      "a new decorator must restore the saved record")

    // Release the restored expiry and wait for its final store write. The
    // record can only be dropped by the restored decorator's expiry path.
    await waitUntil { restoredExpiryGate.waitingCount == 1 }
    restoredExpiryGate.releaseAll()
    await waitUntil { store.loadTemporaryUnblocks(for: mock.id).isEmpty }

    #expect(restoredMock.deleteDomainCallCount == 1, "the restored record must expire once")
    #expect(restoredMock.deleteDomainLastDomain == "late.com")
    #expect(
      store.loadTemporaryUnblocks(for: mock.id).isEmpty,
      "the restored decorator must clear the expired record")
    await restored.close()
  }

  @Test("close during an expiry delete stops the cleanup")
  func closeDuringExpiryDeleteStopsCleanup() async {
    let mock = MockPiholeAPI(version: .v5)
    let store = MockTempUnblockStore()
    let record = TempUnblockRecord(
      domain: "expiring.com", uuid: "uuid-expiry", startDateUTC: Date(), durationSeconds: 0.5)
    store.saveTemporaryUnblocks([record], for: mock.id)
    mock.getDomainsStub = .success([
      DomainEntry(id: 1, domain: "expiring.com", type: 0, comment: nil)
    ])
    mock.getDomainStub = .success(
      DomainEntry(id: 1, domain: "expiring.com", type: 0, comment: "uuid-expiry"))
    let deleteGate = CallGate()
    let snapshot = ExpiryStateSnapshot()
    let center = NotificationCenter()
    let posted = PostedDomainsBox()
    let token = center.addObserver(forName: .domainUnblockExpired, object: nil, queue: nil) { notification in
      if let domain = notification.userInfo?["domain"] as? String {
        posted.domains.append(domain)
      }
    }
    mock.deleteDomainHandler = { _, _ in
      // The expiry call is the first one and parks. A later call only starts
      // after the expiry task released the domain gate, so capturing here sees
      // every expiry side effect and none of the later call's own writes.
      guard mock.deleteDomainCallCount > 1 else {
        await deleteGate.wait()
        return
      }
      snapshot.secondDeleteEntered = true
      snapshot.postedDomains = posted.domains
      snapshot.saveCallCount = store.saveTemporaryUnblocksCallCount
      snapshot.storedRecords = store.loadTemporaryUnblocks(for: mock.id)
    }
    defer {
      center.removeObserver(token)
      deleteGate.releaseAll()
    }

    let decorator = TemporaryUnblockPiholeServiceDecorator(
      service: mock, storage: store, notificationCenter: center, sleep: { _ in })
    await waitUntil { deleteGate.waitingCount == 1 }

    await decorator.close()
    let savesAfterClose = store.saveTemporaryUnblocksCallCount

    // A second user call on the same domain queues on the domain gate held by
    // the expiry task. Its arrival at the wrapped client proves that
    // `removeExpired` returned, so the absence assertions cannot miss late work.
    let followUp = Task { try? await decorator.deleteDomain("expiring.com", from: .allow) }
    await waitUntil { decorator.domainWaiterCount(for: "expiring.com") == 1 }
    deleteGate.releaseAll()
    await followUp.value

    #expect(snapshot.secondDeleteEntered, "the follow-up call must reach the wrapped client")
    #expect(snapshot.postedDomains.isEmpty, "close must suppress the expiry notification")
    #expect(
      snapshot.saveCallCount == savesAfterClose,
      "close must stop the expiry from writing records")
    #expect(
      snapshot.storedRecords == [record],
      "the expired-looking record must stay for the next launch")
  }

  @Test("identity delegates to wrapped service")
  func identityDelegates() {
    let id = UUID()
    let mock = MockPiholeAPI(id: id, label: "test-label", url: "http://test.url", version: .v5)
    let decorator = makeDecorator(service: mock)

    #expect(decorator.id == id)
    #expect(decorator.label == "test-label")
    decorator.label = "updated"
    #expect(mock.label == "updated")
    #expect(decorator.url == "http://test.url")
    decorator.url = "http://new.url"
    #expect(mock.url == "http://new.url")
    #expect(decorator.version == .v5)
    decorator.version = .v6
    #expect(mock.version == .v6)
  }

  // MARK: - Init-time reconciliation

  private func prepopulate(
    suite: UserDefaults,
    serviceId: UUID,
    records: [TempUnblockRecord]
  ) {
    Defaults[.tempUnblocks(for: serviceId, suite: suite)] = records
  }

  @Test("Reconciliation: server has domain → record kept, expiry runs")
  func reconcileDomainStillOnServer() async throws {
    let mock = MockPiholeAPI()
    mock.getDomainStub = .success(DomainEntry(id: 1, domain: "tracker.com", type: 0, comment: "uuid-1"))
    mock.getDomainsStub = .success([
      DomainEntry(id: 1, domain: "tracker.com", type: 0, comment: nil)
    ])
    mock.deleteDomainStub = .success(())

    let suite = TestDefaults.makeSuite()
    let record = TempUnblockRecord(
      domain: "tracker.com",
      uuid: "uuid-1",
      startDateUTC: Date(),
      durationSeconds: 0.5
    )
    prepopulate(suite: suite, serviceId: mock.id, records: [record])

    let decorator = makeDecorator(service: mock, suite: suite)
    // Expiry fires immediately (sleep is mocked)
    #expect(await eventually { mock.deleteDomainCallCount == 1 }, "Kept record should be expired")
    #expect(mock.getDomainsCallCount == 1, "Reconciliation should fetch domains")
    let afterExpiry = Defaults[.tempUnblocks(for: mock.id, suite: suite)]
    #expect(afterExpiry.isEmpty, "Record should be removed after expiry")
  }

  @Test("Reconciliation: server missing domain → stale record removed")
  func reconcileDomainMissingFromServer() async throws {
    let mock = MockPiholeAPI()
    mock.getDomainsStub = .success([])

    let suite = TestDefaults.makeSuite()
    let record = TempUnblockRecord(
      domain: "stale-tracker.com",
      uuid: "uuid-2",
      startDateUTC: Date(),
      durationSeconds: 3600
    )
    prepopulate(suite: suite, serviceId: mock.id, records: [record])

    let decorator = makeDecorator(service: mock, suite: suite)

    // Stale record should be removed by reconciliation
    #expect(
      await eventually { Defaults[.tempUnblocks(for: mock.id, suite: suite)].isEmpty },
      "Stale record should be removed during reconciliation"
    )
    #expect(mock.getDomainsCallCount == 1, "Should have fetched domains for reconciliation")
    // No expiry should fire since record was removed
    #expect(mock.deleteDomainCallCount == 0)
  }

  @Test("Reconciliation: server unreachable → expiry task started anyway")
  func reconcileServerUnreachable() async throws {
    let mock = MockPiholeAPI()
    mock.getDomainStub = .success(DomainEntry(id: 1, domain: "tracker.com", type: 0, comment: "uuid-3"))
    mock.getDomainsStub = .failure(PiholeError.server(500, "Down"))
    mock.deleteDomainStub = .success(())

    let suite = TestDefaults.makeSuite()
    let record = TempUnblockRecord(
      domain: "tracker.com",
      uuid: "uuid-3",
      startDateUTC: Date(),
      durationSeconds: 0.5
    )
    prepopulate(suite: suite, serviceId: mock.id, records: [record])

    let decorator = makeDecorator(service: mock, suite: suite)

    #expect(await eventually { mock.deleteDomainCallCount == 1 }, "Fallback expiry should delete domain")
    #expect(mock.getDomainsCallCount == 1, "Reconciliation should try to fetch domains")
    let afterExpiry = Defaults[.tempUnblocks(for: mock.id, suite: suite)]
    #expect(afterExpiry.isEmpty, "Record should be removed after expiry")
  }

  @Test("Reconciliation: mixed records — matching kept, stale removed")
  func reconcileMixedRecords() async throws {
    let mock = MockPiholeAPI()
    mock.getDomainStub = .success(DomainEntry(id: 1, domain: "active.com", type: 0, comment: "uuid-4"))
    mock.getDomainsStub = .success([
      DomainEntry(id: 1, domain: "active.com", type: 0, comment: nil)
    ])

    let suite = TestDefaults.makeSuite()
    let records = [
      TempUnblockRecord(
        domain: "active.com",
        uuid: "uuid-4",
        startDateUTC: Date(),
        durationSeconds: 3600
      ),
      TempUnblockRecord(
        domain: "expired.com",
        uuid: "uuid-5",
        startDateUTC: Date(),
        durationSeconds: 3600
      )
    ]
    prepopulate(suite: suite, serviceId: mock.id, records: records)

    let decorator = makeDecorator(service: mock, suite: suite)

    // Reconciliation ran, then expiry cleaned up the surviving record
    #expect(await eventually { mock.deleteDomainCallCount == 1 }, "Kept record should be expired")
    #expect(mock.getDomainsCallCount == 1, "Reconciliation should fetch domains")
    let persisted = Defaults[.tempUnblocks(for: mock.id, suite: suite)]
    #expect(persisted.isEmpty, "All records should be removed (stale filtered, matching expired)")
  }

  // MARK: - v5 probe-first flow and expiry guard

  // MARK: - Temporary unblock bookkeeping

  @Test("an allow entry that is already there is left alone and not tracked")
  func alreadyPresentEntryIsNotTracked() async throws {
    let mock = MockPiholeAPI(version: .v5)
    mock.addDomainStub = .success(.alreadyPresent)
    let suite = TestDefaults.makeSuite()
    let decorator = makeParkingDecorator(service: mock, suite: suite)

    try await decorator.unblockDomain("x.com", duration: 60)

    #expect(mock.addDomainCallCount == 1)
    #expect(mock.addDomainLastDomain == "x.com")
    #expect(mock.addDomainLastList == .allow)
    #expect(
      Defaults[.tempUnblocks(for: mock.id, suite: suite)].isEmpty,
      "An entry we did not add is not ours to expire")
  }

  @Test("a fresh allow entry is tracked")
  func freshEntryIsTracked() async throws {
    let mock = MockPiholeAPI(version: .v5)
    mock.addDomainStub = .success(.added)
    let suite = TestDefaults.makeSuite()
    let decorator = makeParkingDecorator(service: mock, suite: suite)

    try await decorator.unblockDomain("x.com", duration: 60)

    #expect(mock.addDomainCallCount == 1)
    #expect(Defaults[.tempUnblocks(for: mock.id, suite: suite)].count == 1)
  }

  @Test("An add failure propagates when recovery cannot confirm ownership")
  func addFailurePropagates() async throws {
    let mock = MockPiholeAPI(version: .v5)
    mock.addDomainStub = .failure(PiholeError.network("down"))
    let suite = TestDefaults.makeSuite()
    let decorator = makeParkingDecorator(service: mock, suite: suite)

    await #expect(throws: PiholeError.network("down")) {
      try await decorator.unblockDomain("x.com", duration: 60)
    }
    #expect(mock.addDomainCallCount == 3)
    #expect(mock.getDomainCallCount == 3)
    #expect(Defaults[.tempUnblocks(for: mock.id, suite: suite)].isEmpty)
  }

  @Test("expiry probes the allow list before deletion")
  func expiryProbesBeforeDeletion() async throws {
    let mock = MockPiholeAPI(version: .v5)
    mock.getDomainStub = .success(DomainEntry(id: 1, domain: "x.com", type: 0, comment: "uuid-v5"))
    mock.getDomainsStub = .success([DomainEntry(id: 1, domain: "x.com", type: 0, comment: nil)])
    mock.deleteDomainStub = .success(())

    let suite = TestDefaults.makeSuite()
    Defaults[.tempUnblocks(for: mock.id, suite: suite)] = [
      TempUnblockRecord(domain: "x.com", uuid: "uuid-v5", startDateUTC: Date(), durationSeconds: 0.5)
    ]

    let decorator = TemporaryUnblockPiholeServiceDecorator(
      service: mock,
      storage: makeTestTempUnblockStore(suite: suite), sleep: { _ in })
    _ = decorator

    #expect(
      await eventually { mock.deleteDomainCallCount == 1 },
      "A tracked entry is removed on expiry, from the allow list only")
    #expect(mock.deleteDomainLastList == .allow)
    #expect(mock.getDomainsCallCount == 1, "Reconciliation reads the list once")
    #expect(mock.getDomainCallCount == 1, "Expiry checks whether the entry still exists")
  }

}

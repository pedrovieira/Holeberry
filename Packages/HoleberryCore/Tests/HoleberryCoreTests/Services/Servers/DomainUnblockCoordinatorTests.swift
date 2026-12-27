import Defaults
import Foundation
import HoleberryCoreTestSupport
import Testing

@testable import HoleberryCore

@MainActor
@Suite("DomainUnblockCoordinator")
struct DomainUnblockCoordinatorTests {
  private func makeCoordinator(
    service: MockPiholeAPI,
    version: PiholeVersion,
    spawner: any BackgroundTaskSpawning = LiveBackgroundTaskSpawner(),
    suite: UserDefaults = TestDefaults.makeSuite()
  ) -> DomainUnblockCoordinator {
    makeStartedCoordinator(
      service: service, version: version, store: makeTestTempUnblockStore(suite: suite), spawner: spawner)
  }

  /// Like `makeCoordinator`, but every sleep parks until the test cancels it, so
  /// scheduled records can be observed before any expiry side effect.
  private func makeParkingCoordinator(
    service: MockPiholeAPI,
    version: PiholeVersion,
    sleeper: SleepRecorder,
    spawner: any BackgroundTaskSpawning = LiveBackgroundTaskSpawner(),
    suite: UserDefaults = TestDefaults.makeSuite()
  ) -> DomainUnblockCoordinator {
    makeStartedCoordinator(
      service: service,
      version: version,
      store: makeTestTempUnblockStore(suite: suite),
      retrySleep: { _ in },
      sleep: sleeper.sleep,
      spawner: spawner)
  }

  /// Builds a coordinator and runs the explicit start step, mirroring the old
  /// decorator init that tests relied on.
  private func makeStartedCoordinator(
    service: MockPiholeAPI,
    version: PiholeVersion,
    store: any TempUnblockStoring,
    notificationCenter: NotificationCenter = .default,
    retrySleep: @escaping @Sendable (Duration) async throws -> Void = { _ in },
    sleep: @escaping (TimeInterval) async throws -> Void = { _ in },
    spawner: any BackgroundTaskSpawning = LiveBackgroundTaskSpawner()
  ) -> DomainUnblockCoordinator {
    let connection = ServerConnection(client: service)
    let coordinator = DomainUnblockCoordinator(
      serverID: service.id,
      connection: connection,
      store: store,
      policy: ConcreteDomainUnblockPolicyFactory().makePolicy(for: .pihole(version)),
      notificationCenter: notificationCenter,
      retrySleep: retrySleep,
      sleep: sleep,
      spawner: spawner
    )
    coordinator.start()
    return coordinator
  }

  // MARK: - start

  @Test("start is idempotent and reconciles once")
  func coordinatorStartIsIdempotent() async {
    let api = MockPiholeAPI(version: .v5)
    api.getDomainsStub = .success([DomainEntry(id: 1, domain: "tracker.com", type: 0, comment: nil)])
    let store = MockTempUnblockStore()
    store.temporaryUnblocks[api.id] = [
      TempUnblockRecord(domain: "tracker.com", uuid: "uuid-start", startDateUTC: Date(), durationSeconds: 3600)
    ]
    let connection = ServerConnection(client: api)
    let coordinator = DomainUnblockCoordinator(
      serverID: api.id,
      connection: connection,
      store: store,
      policy: ConcreteDomainUnblockPolicyFactory().makePolicy(for: .pihole(api.version)),
      sleep: { _ in })

    coordinator.start()
    coordinator.start()
    await settle()

    #expect(api.getDomainsCallCount == 1, "a second start must not reconcile again")
    #expect(store.loadTemporaryUnblocksCallCount == 1, "a second start must not reload records")
  }

  @Test("Construction sends no requests and touches no storage")
  func constructionSendsNoRequests() async {
    let api = MockPiholeAPI(version: .v5)
    let store = MockTempUnblockStore()
    store.temporaryUnblocks[api.id] = [
      TempUnblockRecord(domain: "tracker.com", uuid: "uuid-build", startDateUTC: Date(), durationSeconds: 3600)
    ]
    let connection = ServerConnection(client: api)
    _ = DomainUnblockCoordinator(
      serverID: api.id,
      connection: connection,
      store: store,
      policy: ConcreteDomainUnblockPolicyFactory().makePolicy(for: .pihole(api.version)),
      sleep: { _ in })
    await settle()

    #expect(api.getDomainsCallCount == 0)
    #expect(api.getDomainCallCount == 0)
    #expect(api.addDomainCallCount == 0)
    #expect(api.deleteDomainCallCount == 0)
    #expect(store.saveTemporaryUnblocksCallCount == 0)
    #expect(store.loadTemporaryUnblocksCallCount == 0)
  }

  // MARK: - unblockDomain (temporary)

  @Test("Temporary unblock adds with a tracking comment")
  func unblockDomainAddsTrackingComment() async throws {
    let mock = MockPiholeAPI()
    mock.addDomainStub = .success(.added)
    let suite = TestDefaults.makeSuite()
    let sleeper = SleepRecorder()
    defer { sleeper.cancelAll() }
    let coordinator = makeParkingCoordinator(
      service: mock, version: .v6, sleeper: sleeper, suite: suite)

    try await coordinator.unblockDomain("doubleclick.net", duration: 300)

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
    let coordinator = makeCoordinator(service: mock, version: .v6, suite: suite)

    try await coordinator.unblockDomain("permanent.com", duration: nil)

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

    let suite = TestDefaults.makeSuite()
    let tasks = TrackingTaskSpawner()
    let coordinator = makeCoordinator(service: mock, version: .v6, spawner: tasks, suite: suite)
    try await coordinator.unblockDomain("test.com", duration: 0.5)

    // Wait for expiry
    await tasks.waitUntilIdle()
    #expect(mock.deleteDomainCallCount == 1, "Should delete domain after expiry")
    #expect(
      Defaults[.tempUnblocks(for: mock.id, suite: suite)].isEmpty,
      "Expiry should remove the stored record"
    )
    withExtendedLifetime(coordinator) {}
  }

  @Test("Auto-expiry failure marks pending")
  func autoExpiryFailureMarksPending() async throws {
    let mock = MockPiholeAPI()
    mock.getDomainHandler = { [weak mock] domain in
      DomainEntry(id: 1, domain: domain, type: 0, comment: mock?.addDomainLastComment)
    }
    mock.addDomainStub = .success(.added)
    mock.deleteDomainStub = .failure(ServerError.server(500, "Overloaded"))

    // The expiry delay parks first; resuming it runs the failing delete, which
    // schedules the first retry backoff and parks again.
    let suite = TestDefaults.makeSuite()
    let sleeper = SleepRecorder()
    defer { sleeper.cancelAll() }
    let tasks = TrackingTaskSpawner()
    let coordinator = makeStartedCoordinator(
      service: mock,
      version: .v6,
      store: makeTestTempUnblockStore(suite: suite),
      sleep: sleeper.sleep,
      spawner: tasks)
    defer { coordinator.stop() }
    try await coordinator.unblockDomain("test.com", duration: 0.5)

    await sleeper.nextSleep().resume()
    let retry = await sleeper.nextSleep()
    #expect(retry.duration == 30, "The first retry backoff follows the failing expiry")
    #expect(mock.deleteDomainCallCount == 1, "Expiry should attempt deletion once")
    let records = Defaults[.tempUnblocks(for: mock.id, suite: suite)]
    #expect(
      records.count == 1 && records.first?.pendingRemoval == true,
      "Expiry failure should keep the saved record pending removal")
    retry.cancel()
    await tasks.waitUntilIdle()
  }

  // MARK: - Retry

  @Test("Retry succeeds after transient expiry failure")
  func retrySucceedsAfterTransientFailure() async throws {
    let mock = MockPiholeAPI()
    mock.getDomainHandler = { [weak mock] domain in
      DomainEntry(id: 1, domain: domain, type: 0, comment: mock?.addDomainLastComment)
    }
    mock.addDomainStub = .success(.added)
    mock.deleteDomainStub = .failure(ServerError.server(500, "Overloaded"))

    let suite = TestDefaults.makeSuite()
    let sleeper = SleepRecorder()
    defer { sleeper.cancelAll() }
    let tasks = TrackingTaskSpawner()
    let coordinator = makeStartedCoordinator(
      service: mock,
      version: .v6,
      store: makeTestTempUnblockStore(suite: suite),
      sleep: sleeper.sleep,
      spawner: tasks)
    defer { coordinator.stop() }
    try await coordinator.unblockDomain("test.com", duration: 0.5)

    // First expiry delete attempt fails…
    await sleeper.nextSleep().resume()
    let retry = await sleeper.nextSleep()
    #expect(retry.duration == 30)
    #expect(mock.deleteDomainCallCount == 1)
    // …then the retry succeeds and the record is cleaned up
    mock.deleteDomainStub = .success(())
    retry.resume()
    await tasks.waitUntilIdle()
    #expect(
      Defaults[.tempUnblocks(for: mock.id, suite: suite)].isEmpty,
      "Record should be removed after successful retry")
    #expect(mock.deleteDomainCallCount == 2)
  }

  @Test("Retry failures keep retrying with growing count")
  func retryPersistentFailure() async throws {
    let mock = MockPiholeAPI()
    mock.getDomainHandler = { [weak mock] domain in
      DomainEntry(id: 1, domain: domain, type: 0, comment: mock?.addDomainLastComment)
    }
    mock.addDomainStub = .success(.added)
    mock.deleteDomainStub = .failure(ServerError.server(500, "Overloaded"))

    let suite = TestDefaults.makeSuite()
    let sleeper = SleepRecorder()
    defer { sleeper.cancelAll() }
    let tasks = TrackingTaskSpawner()
    let coordinator = makeStartedCoordinator(
      service: mock,
      version: .v6,
      store: makeTestTempUnblockStore(suite: suite),
      sleep: sleeper.sleep,
      spawner: tasks)
    defer { coordinator.stop() }
    try await coordinator.unblockDomain("test.com", duration: 0.5)

    // Expiry plus two retries, each failing, reach retryCount 3.
    await sleeper.nextSleep().resume()
    let firstRetry = await sleeper.nextSleep()
    #expect(firstRetry.duration == 30)
    firstRetry.resume()
    let secondRetry = await sleeper.nextSleep()
    #expect(secondRetry.duration == 120)
    secondRetry.resume()
    let thirdRetry = await sleeper.nextSleep()
    #expect(thirdRetry.duration == 600)

    #expect(Defaults[.tempUnblocks(for: mock.id, suite: suite)].first?.retryCount == 3)
    #expect(mock.deleteDomainCallCount == 3)
    let record = Defaults[.tempUnblocks(for: mock.id, suite: suite)].first
    #expect(record?.pendingRemoval == true, "Record should stay pending while retries fail")
    #expect(record?.retryCount == 3)
    thirdRetry.cancel()
    await tasks.waitUntilIdle()
  }

  @Test("Retry with unknown error removes record")
  func retryUnknownErrorRemovesRecord() async throws {
    let mock = MockPiholeAPI()
    mock.getDomainHandler = { [weak mock] domain in
      DomainEntry(id: 1, domain: domain, type: 0, comment: mock?.addDomainLastComment)
    }
    mock.addDomainStub = .success(.added)
    mock.deleteDomainStub = .failure(ServerError.server(500, "Overloaded"))

    let suite = TestDefaults.makeSuite()
    let sleeper = SleepRecorder()
    defer { sleeper.cancelAll() }
    let tasks = TrackingTaskSpawner()
    let coordinator = makeStartedCoordinator(
      service: mock,
      version: .v6,
      store: makeTestTempUnblockStore(suite: suite),
      sleep: sleeper.sleep,
      spawner: tasks)
    try await coordinator.unblockDomain("test.com", duration: 0.5)

    await sleeper.nextSleep().resume()
    let retry = await sleeper.nextSleep()
    mock.deleteDomainStub = .failure(ServerError.unknown("Domain not found"))
    retry.resume()
    await tasks.waitUntilIdle()
    #expect(
      Defaults[.tempUnblocks(for: mock.id, suite: suite)].isEmpty,
      "Unknown error should drop the record without further retries")
    #expect(mock.deleteDomainCallCount == 2)
    withExtendedLifetime(coordinator) {}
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
    var followUpEntered = false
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

    let tasks = TrackingTaskSpawner()
    let coordinator = makeStartedCoordinator(
      service: mock,
      version: .v6,
      store: makeTestTempUnblockStore(suite: TestDefaults.makeSuite()),
      notificationCenter: center,
      sleep: { _ in },
      spawner: tasks)
    try await coordinator.unblockDomain("notify-expiry.com", duration: 0.5)

    await tasks.waitUntilIdle()
    #expect(
      posted.domains.contains("notify-expiry.com"),
      "Expiry should post .domainUnblockExpired with the domain"
    )
    withExtendedLifetime(coordinator) {}
  }

  // MARK: - stop

  @Test("start after stop does nothing")
  func startAfterStopDoesNothing() async {
    let mock = MockPiholeAPI(version: .v5)
    let store = MockTempUnblockStore()
    store.saveTemporaryUnblocks(
      [
        TempUnblockRecord(
          domain: "saved.com", uuid: "uuid-start", startDateUTC: Date(), durationSeconds: 3600)
      ],
      for: mock.id)
    let coordinator = DomainUnblockCoordinator(
      serverID: mock.id,
      connection: ServerConnection(client: mock),
      store: store,
      policy: ConcreteDomainUnblockPolicyFactory().makePolicy(for: .pihole(mock.version)),
      sleep: { _ in })
    coordinator.stop()
    coordinator.start()
    await settle()

    #expect(mock.getDomainsCallCount == 0)
    #expect(mock.getDomainCallCount == 0)
    #expect(mock.addDomainCallCount == 0)
    #expect(mock.deleteDomainCallCount == 0)
    #expect(store.loadTemporaryUnblocksCallCount == 0)
  }

  @Test("stop cancels sleeping expiry timers and retry backoffs")
  func stopCancelsSleepingTimersAndRetries() async throws {
    let mock = MockPiholeAPI(version: .v5)
    mock.getDomainsStub = .success([DomainEntry(id: 1, domain: "retrying.com", type: 0, comment: nil)])
    mock.addDomainStub = .success(.added)
    let store = MockTempUnblockStore()
    store.saveTemporaryUnblocks(
      [
        TempUnblockRecord(
          domain: "retrying.com",
          uuid: "uuid-retry",
          startDateUTC: Date(),
          durationSeconds: 0.5,
          pendingRemoval: true,
          retryCount: 0
        )
      ],
      for: mock.id)
    let retryGate = CallGate()
    let expiryGate = CallGate()
    let coordinator = makeStartedCoordinator(
      service: mock,
      version: .v5,
      store: store,
      sleep: { duration in
        if duration < 60 {
          await retryGate.wait()
        } else {
          await expiryGate.wait()
        }
      })
    await waitUntil { retryGate.waitingCount == 1 }

    try await coordinator.unblockDomain("timed.com", duration: 300)
    await waitUntil { expiryGate.waitingCount == 1 }
    let getDomainCallsBeforeStop = mock.getDomainCallCount

    coordinator.stop()
    retryGate.releaseAll()
    expiryGate.releaseAll()
    await settle()

    #expect(mock.getDomainCallCount == getDomainCallsBeforeStop)
    #expect(mock.deleteDomainCallCount == 0)
    #expect(store.loadTemporaryUnblocks(for: mock.id).count == 2)
  }

  @Test("a removal already in flight finishes after stop")
  func stopLetsRunningRemovalFinish() async {
    let mock = MockPiholeAPI(version: .v5)
    let store = MockTempUnblockStore()
    let record = TempUnblockRecord(
      domain: "expiring.com", uuid: "uuid-expiry", startDateUTC: Date(), durationSeconds: 0.5)
    store.saveTemporaryUnblocks([record], for: mock.id)
    mock.getDomainsStub = .success([
      DomainEntry(id: 1, domain: "expiring.com", type: 0, comment: nil)
    ])
    let readGate = CallGate()
    mock.getDomainHandler = { _ in
      await readGate.wait()
      // The removal must survive stop(); a cancelled task would throw here
      // instead of sending its DELETE.
      try Task.checkCancellation()
      return DomainEntry(id: 1, domain: "expiring.com", type: 0, comment: "uuid-expiry", enabled: true)
    }
    mock.deleteDomainStub = .success(())

    let coordinator = makeStartedCoordinator(
      service: mock, version: .v5, store: store, sleep: { _ in })
    defer { readGate.releaseAll() }
    await waitUntil { readGate.waitingCount == 1 }

    coordinator.stop()
    readGate.releaseAll()
    await coordinator.waitForRunningWork()

    #expect(mock.deleteDomainCallCount == 1, "the running removal must still send its delete")
    #expect(
      store.loadTemporaryUnblocks(for: mock.id).isEmpty,
      "the running removal must finalize its record")
    #expect(
      store.loadTemporaryUnblocks(for: mock.id).first?.pendingRemoval != true,
      "the removal must not become a retry")
  }

  @Test("unblock after stop throws cancellation without sending a request")
  func unblockAfterStopThrowsCancellation() async {
    let mock = MockPiholeAPI(version: .v5)
    let coordinator = makeStartedCoordinator(service: mock, version: .v5, store: MockTempUnblockStore())
    coordinator.stop()

    await #expect(throws: CancellationError.self) {
      try await coordinator.unblockDomain("a.com", duration: 60)
    }
    #expect(mock.addDomainCallCount == 0)
    #expect(mock.getDomainCallCount == 0)
  }

  @Test("an unblock in flight at stop saves its record but starts no timer")
  func inFlightUnblockAfterStopSavesRecordButStartsNoTimer() async throws {
    let mock = MockPiholeAPI(version: .v5)
    mock.addDomainStub = .success(.added)
    let addGate = CallGate()
    let expiryGate = CallGate()
    mock.addDomainHandler = { _, _, _ in
      await addGate.wait()
      return .added
    }
    let store = MockTempUnblockStore()
    let coordinator = makeStartedCoordinator(
      service: mock, version: .v5, store: store, sleep: { _ in await expiryGate.wait() })
    defer {
      addGate.releaseAll()
      expiryGate.releaseAll()
    }

    let unblock = Task { try await coordinator.unblockDomain("late.com", duration: 300) }
    await waitUntil { addGate.waitingCount == 1 }

    coordinator.stop()
    addGate.releaseAll()
    #expect(try await unblock.value == .added)
    await settle()

    #expect(
      store.loadTemporaryUnblocks(for: mock.id).map(\.domain) == ["late.com"],
      "the in-flight unblock must save its record")
    #expect(expiryGate.waitingCount == 0, "stop must not leave an expiry timer")
    expiryGate.releaseAll()
    await settle()
    #expect(mock.deleteDomainCallCount == 0)
  }

  @Test("an unblock in retry backoff keeps retrying after stop")
  func inFlightUnblockKeepsRetryingAfterStop() async throws {
    let mock = MockPiholeAPI(version: .v5)
    mock.addDomainStubQueue = [.failure(ServerError.network("offline")), .success(.added)]
    mock.getDomainStub = .success(nil)
    let retryGate = CallGate()
    let expiryGate = CallGate()
    let store = MockTempUnblockStore()
    let coordinator = makeStartedCoordinator(
      service: mock,
      version: .v5,
      store: store,
      retrySleep: { _ in await retryGate.wait() },
      sleep: { _ in await expiryGate.wait() })
    defer {
      retryGate.releaseAll()
      expiryGate.releaseAll()
    }

    let unblock = Task { try await coordinator.unblockDomain("retry.com", duration: 300) }
    await waitUntil { retryGate.waitingCount == 1 }

    coordinator.stop()
    retryGate.releaseAll()
    #expect(try await unblock.value == .added)
    await settle()

    #expect(mock.addDomainCallCount == 2, "the remaining retry attempt must still run")
    #expect(store.loadTemporaryUnblocks(for: mock.id).map(\.domain) == ["retry.com"])
    #expect(expiryGate.waitingCount == 0, "stop must not leave an expiry timer")
  }

  @Test("a renewal cancels a removal waiting on the domain gate")
  func renewWhileRemovalWaitsOnGateCancelsRemoval() async throws {
    let mock = MockPiholeAPI(version: .v6)
    let store = MockTempUnblockStore()
    let record = TempUnblockRecord(
      domain: "renew.com", uuid: "uuid-renew", startDateUTC: Date(), durationSeconds: 0.5)
    store.saveTemporaryUnblocks([record], for: mock.id)
    mock.getDomainsStub = .success([DomainEntry(id: 1, domain: "renew.com", type: 0, comment: nil)])
    mock.getDomainStub = .success(
      DomainEntry(id: 1, domain: "renew.com", type: 0, comment: "uuid-renew", enabled: true))
    let addGate = CallGate()
    mock.addDomainHandler = { _, _, _ in
      await addGate.wait()
      return .alreadyPresent
    }
    let expiryGate = CallGate()
    let coordinator = makeStartedCoordinator(
      service: mock, version: .v6, store: store, sleep: { _ in await expiryGate.wait() })
    defer {
      coordinator.stop()
      addGate.releaseAll()
      expiryGate.releaseAll()
    }
    await waitUntil { expiryGate.waitingCount == 1 }

    let renewal = Task { try await coordinator.unblockDomain("renew.com", duration: 600) }
    await waitUntil { addGate.waitingCount == 1 }
    expiryGate.releaseAll()
    await waitUntil { coordinator.domainWaiterCount(for: "renew.com") == 1 }

    addGate.releaseAll()
    #expect(try await renewal.value == .renewed)
    await coordinator.waitForRunningWork()
    await settle()

    #expect(mock.deleteDomainCallCount == 0, "renewal must cancel the queued removal")
    let remaining = store.loadTemporaryUnblocks(for: mock.id)
    #expect(remaining.map(\.domain) == ["renew.com"])
    #expect(remaining.first?.durationSeconds == 600)
  }

  @Test("a running reconcile finishes and cancels a stale record after stop")
  func runningReconcileFinishesAfterStop() async {
    let mock = MockPiholeAPI(version: .v5)
    let store = MockTempUnblockStore()
    let record = TempUnblockRecord(
      domain: "stale.com", uuid: "uuid-stale", startDateUTC: Date(), durationSeconds: 3600)
    store.saveTemporaryUnblocks([record], for: mock.id)
    let readGate = CallGate()
    mock.getDomainsHandler = { _ in
      await readGate.wait()
      return []
    }
    let sleepGate = CallGate()
    let coordinator = makeStartedCoordinator(
      service: mock, version: .v5, store: store, sleep: { _ in await sleepGate.wait() })
    defer { readGate.releaseAll() }
    await waitUntil { readGate.waitingCount == 1 }

    coordinator.stop()
    readGate.releaseAll()
    await settle()

    #expect(
      store.loadTemporaryUnblocks(for: mock.id).isEmpty,
      "the running reconcile must drop the stale record")
    #expect(sleepGate.waitingCount == 0, "stop must not start an expiry timer")
    #expect(mock.deleteDomainCallCount == 0)
  }

  @Test("stop stops a pending expiry and keeps the stored records")
  func stopStopsPendingExpiryAndKeepsRecords() async {
    let mock = MockPiholeAPI(version: .v5)
    mock.getDomainsStub = .success([DomainEntry(id: 1, domain: "tracker.com", type: 0, comment: nil)])
    mock.getDomainStub = .success(DomainEntry(id: 1, domain: "tracker.com", type: 0, comment: nil))
    let store = MockTempUnblockStore()
    let record = TempUnblockRecord(
      domain: "tracker.com", uuid: "uuid-stop", startDateUTC: Date(), durationSeconds: 0.5)
    store.saveTemporaryUnblocks([record], for: mock.id)

    let gate = CallGate()
    let connection = ServerConnection(client: mock)
    let coordinator = DomainUnblockCoordinator(
      serverID: mock.id,
      connection: connection,
      store: store,
      policy: ConcreteDomainUnblockPolicyFactory().makePolicy(for: .pihole(mock.version)),
      sleep: { _ in await gate.wait() })
    coordinator.start()
    await waitUntil { gate.waitingCount == 1 }

    coordinator.stop()
    coordinator.stop()
    await connection.close()
    await connection.close()
    let savesAfterStop = store.saveTemporaryUnblocksCallCount
    gate.releaseAll()
    await settle()

    #expect(mock.closeCallCount == 1, "repeated close is a no-op")
    #expect(mock.getDomainCallCount == 0, "a cancelled expiry must not probe the server")
    #expect(mock.deleteDomainCallCount == 0, "a cancelled expiry must not delete the domain")
    #expect(
      store.saveTemporaryUnblocksCallCount == savesAfterStop,
      "no record may be saved after stop")
    #expect(
      store.loadTemporaryUnblocks(for: mock.id) == [record],
      "records stay in storage for the next launch")
  }

  @Test("stop during reconciliation lets it finish without timers")
  func stopDuringReconciliationKeepsRecords() async {
    let mock = MockPiholeAPI(version: .v5)
    mock.getDomainsStub = .success([])
    let store = MockTempUnblockStore()
    let record = TempUnblockRecord(
      domain: "stale.com", uuid: "uuid-reconcile", startDateUTC: Date(), durationSeconds: 3600)
    store.saveTemporaryUnblocks([record], for: mock.id)

    let gate = CallGate()
    let connection = ServerConnection(client: mock)
    let coordinator = DomainUnblockCoordinator(
      serverID: mock.id,
      connection: connection,
      store: store,
      policy: ConcreteDomainUnblockPolicyFactory().makePolicy(for: .pihole(mock.version)),
      sleep: { _ in })
    mock.getDomainsHandler = { _ in
      await gate.wait()
      return []
    }
    coordinator.start()
    await waitUntil { gate.waitingCount == 1 }

    coordinator.stop()
    let savesAfterStop = store.saveTemporaryUnblocksCallCount
    gate.releaseAll()
    await settle()

    // The domain is absent from the server, so the reconcile that was already
    // running finishes by cancelling the stale record. Its save is expected;
    // only new timers are suppressed after stop.
    #expect(
      store.loadTemporaryUnblocks(for: mock.id).isEmpty,
      "a finished reconcile must cancel a record whose domain is gone")
    #expect(
      store.saveTemporaryUnblocksCallCount == savesAfterStop + 1,
      "the finished reconcile must save the cancelled record once")
    #expect(mock.getDomainCallCount == 0, "a cancelled record must not start an expiry timer")
    #expect(mock.deleteDomainCallCount == 0, "no removal may run after the reconcile cancelled it")
    #expect(
      coordinator.expiryTasks.isEmpty && coordinator.retryTasks.isEmpty,
      "a stopped coordinator must not start a new timer")
  }

  @Test("a user unblock that finishes after stop still records its outcome")
  func unblockFinishingAfterStopSavesRecord() async throws {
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
    let connection = ServerConnection(client: mock)
    let coordinator = DomainUnblockCoordinator(
      serverID: mock.id,
      connection: connection,
      store: store,
      policy: ConcreteDomainUnblockPolicyFactory().makePolicy(for: .pihole(mock.version)),
      sleep: { _ in await expiryGate.wait() })
    coordinator.start()
    defer {
      addGate.releaseAll()
      expiryGate.releaseAll()
    }

    let unblock = Task { try await coordinator.unblockDomain("late.com", duration: 300) }
    await waitUntil { addGate.waitingCount == 1 }

    coordinator.stop()
    addGate.releaseAll()
    _ = try await unblock.value
    await settle()

    let saved = store.loadTemporaryUnblocks(for: mock.id)
    #expect(saved.map(\.domain) == ["late.com"], "the late unblock must save its record")
    #expect(expiryGate.waitingCount == 0, "stop must not leave an expiry timer")
    expiryGate.releaseAll()
    await settle()
    #expect(mock.deleteDomainCallCount == 0, "no expiry may run after stop")

    let restoredMock = MockPiholeAPI(id: mock.id, version: .v5)
    restoredMock.getDomainsStub = .success([
      DomainEntry(id: 1, domain: "late.com", type: 0, comment: saved.first?.uuid)
    ])
    restoredMock.getDomainStub = .success(
      DomainEntry(id: 1, domain: "late.com", type: 0, comment: saved.first?.uuid))
    restoredMock.deleteDomainStub = .success(())
    let restoredExpiryGate = CallGate()
    let restored = DomainUnblockCoordinator(
      serverID: mock.id,
      connection: ServerConnection(client: restoredMock),
      store: store,
      policy: ConcreteDomainUnblockPolicyFactory().makePolicy(for: .pihole(restoredMock.version)),
      sleep: { _ in await restoredExpiryGate.wait() })
    restored.start()
    await waitUntil { restoredMock.getDomainsCallCount == 1 }
    #expect(
      store.loadTemporaryUnblocks(for: mock.id).map(\.domain) == ["late.com"],
      "a new coordinator must restore the saved record")

    // Release the restored expiry and wait for its final store write. The
    // record can only be dropped by the restored coordinator's expiry path.
    await waitUntil { restoredExpiryGate.waitingCount == 1 }
    restoredExpiryGate.releaseAll()
    await waitUntil { store.loadTemporaryUnblocks(for: mock.id).isEmpty }

    #expect(restoredMock.deleteDomainCallCount == 1, "the restored record must expire once")
    #expect(restoredMock.deleteDomainLastDomain == "late.com")
    #expect(
      store.loadTemporaryUnblocks(for: mock.id).isEmpty,
      "the restored coordinator must clear the expired record")
    restored.stop()
  }

  @Test("stop during an expiry delete lets the cleanup finish")
  func stopDuringExpiryDeleteStopsCleanup() async {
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
      await deleteGate.wait()
      // The in-flight DELETE must survive stop(); a cancelled task throws here.
      try Task.checkCancellation()
    }
    mock.addDomainHandler = { _, _, _ in
      // The follow-up call queued on the domain gate enters here only after the
      // expiry task released it, so capturing here sees every expiry side effect
      // and none of the follow-up call's own writes.
      snapshot.followUpEntered = true
      snapshot.postedDomains = posted.domains
      snapshot.saveCallCount = store.saveTemporaryUnblocksCallCount
      snapshot.storedRecords = store.loadTemporaryUnblocks(for: mock.id)
      return .added
    }
    defer {
      center.removeObserver(token)
      deleteGate.releaseAll()
    }

    let connection = ServerConnection(client: mock)
    let coordinator = DomainUnblockCoordinator(
      serverID: mock.id,
      connection: connection,
      store: store,
      policy: ConcreteDomainUnblockPolicyFactory().makePolicy(for: .pihole(mock.version)),
      notificationCenter: center,
      sleep: { _ in }
    )
    coordinator.start()
    await waitUntil { deleteGate.waitingCount == 1 }

    // A follow-up user call on the same domain queues on the domain gate held
    // by the expiry task. Its arrival at the wrapped client proves that
    // `removeExpired` returned, so the snapshot sees the final expiry state.
    let followUp = Task { try await coordinator.unblockDomain("expiring.com", duration: nil) }
    await waitUntil { coordinator.domainWaiterCount(for: "expiring.com") == 1 }
    coordinator.stop()
    let savesAfterStop = store.saveTemporaryUnblocksCallCount

    deleteGate.releaseAll()
    _ = try? await followUp.value

    // The DELETE was already inside `attemptRemoval` when stop() ran, so it
    // finishes and finalizes normally; stop() only prevents new timers.
    #expect(snapshot.followUpEntered, "the follow-up call must reach the wrapped client")
    #expect(
      snapshot.postedDomains == ["expiring.com"],
      "the in-flight expiry must post .domainUnblockExpired")
    #expect(
      snapshot.saveCallCount == savesAfterStop + 1,
      "the finishing expiry must save the finalized record")
    #expect(
      snapshot.storedRecords.isEmpty,
      "the finished expiry must drop the record instead of leaving it pending")
    #expect(mock.deleteDomainCallCount == 1, "the in-flight expiry DELETE must complete once")
    #expect(
      store.loadTemporaryUnblocks(for: mock.id).isEmpty,
      "the finalized record must stay out of storage")
    #expect(
      coordinator.expiryTasks.isEmpty && coordinator.retryTasks.isEmpty,
      "a stopped coordinator must not start a new timer")
  }

  // MARK: - Reconciliation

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

    let tasks = TrackingTaskSpawner()
    let coordinator = makeCoordinator(service: mock, version: .v6, spawner: tasks, suite: suite)
    defer { coordinator.stop() }
    // Expiry fires immediately (sleep is mocked)
    await tasks.waitUntilIdle()
    #expect(
      Defaults[.tempUnblocks(for: mock.id, suite: suite)].isEmpty,
      "Record should be removed after expiry"
    )
    #expect(mock.deleteDomainCallCount == 1, "Kept record should be expired")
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

    let tasks = TrackingTaskSpawner()
    let coordinator = makeCoordinator(service: mock, version: .v6, spawner: tasks, suite: suite)
    defer { coordinator.stop() }

    // Stale record should be removed by reconciliation
    await tasks.waitUntilIdle()
    #expect(
      Defaults[.tempUnblocks(for: mock.id, suite: suite)].isEmpty,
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
    mock.getDomainsStub = .failure(ServerError.server(500, "Down"))
    mock.deleteDomainStub = .success(())

    let suite = TestDefaults.makeSuite()
    let record = TempUnblockRecord(
      domain: "tracker.com",
      uuid: "uuid-3",
      startDateUTC: Date(),
      durationSeconds: 0.5
    )
    prepopulate(suite: suite, serviceId: mock.id, records: [record])

    let tasks = TrackingTaskSpawner()
    let coordinator = makeCoordinator(service: mock, version: .v6, spawner: tasks, suite: suite)
    defer { coordinator.stop() }

    await tasks.waitUntilIdle()
    #expect(
      Defaults[.tempUnblocks(for: mock.id, suite: suite)].isEmpty,
      "Record should be removed after expiry"
    )
    #expect(mock.deleteDomainCallCount == 1, "Fallback expiry should delete domain")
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

    let tasks = TrackingTaskSpawner()
    let coordinator = makeCoordinator(service: mock, version: .v6, spawner: tasks, suite: suite)
    defer { coordinator.stop() }

    // Reconciliation ran, then expiry cleaned up the surviving record
    await tasks.waitUntilIdle()
    #expect(
      Defaults[.tempUnblocks(for: mock.id, suite: suite)].isEmpty,
      "All records should be removed (stale filtered, matching expired)"
    )
    #expect(mock.deleteDomainCallCount == 1, "Kept record should be expired")
    #expect(mock.getDomainsCallCount == 1, "Reconciliation should fetch domains")
    let persisted = Defaults[.tempUnblocks(for: mock.id, suite: suite)]
    #expect(persisted.isEmpty, "All records should be removed (stale filtered, matching expired)")
  }

  // MARK: - Temporary unblock bookkeeping

  @Test("an allow entry that is already there is left alone and not tracked")
  func alreadyPresentEntryIsNotTracked() async throws {
    let mock = MockPiholeAPI(version: .v5)
    mock.addDomainStub = .success(.alreadyPresent)
    let suite = TestDefaults.makeSuite()
    let sleeper = SleepRecorder()
    defer { sleeper.cancelAll() }
    let coordinator = makeParkingCoordinator(service: mock, version: .v5, sleeper: sleeper, suite: suite)

    try await coordinator.unblockDomain("x.com", duration: 60)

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
    let sleeper = SleepRecorder()
    defer { sleeper.cancelAll() }
    let coordinator = makeParkingCoordinator(service: mock, version: .v5, sleeper: sleeper, suite: suite)

    try await coordinator.unblockDomain("x.com", duration: 60)

    #expect(mock.addDomainCallCount == 1)
    #expect(Defaults[.tempUnblocks(for: mock.id, suite: suite)].count == 1)
  }

  @Test("An add failure propagates when recovery cannot confirm ownership")
  func addFailurePropagates() async throws {
    let mock = MockPiholeAPI(version: .v5)
    mock.addDomainStub = .failure(ServerError.network("down"))
    let suite = TestDefaults.makeSuite()
    let sleeper = SleepRecorder()
    defer { sleeper.cancelAll() }
    let coordinator = makeParkingCoordinator(service: mock, version: .v5, sleeper: sleeper, suite: suite)

    await #expect(throws: ServerError.network("down")) {
      try await coordinator.unblockDomain("x.com", duration: 60)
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

    let tasks = TrackingTaskSpawner()
    let coordinator = makeStartedCoordinator(
      service: mock,
      version: .v5,
      store: makeTestTempUnblockStore(suite: suite),
      sleep: { _ in },
      spawner: tasks)
    defer { coordinator.stop() }

    await tasks.waitUntilIdle()
    #expect(
      mock.deleteDomainCallCount == 1,
      "A tracked entry is removed on expiry, from the allow list only")
    #expect(mock.deleteDomainLastList == .allow)
    #expect(mock.getDomainsCallCount == 1, "Reconciliation reads the list once")
    #expect(mock.getDomainCallCount == 1, "Expiry checks whether the entry still exists")
  }

  // MARK: - In-progress duplicates

  @Test(
    "Overlapping temporary and permanent requests skip a normalized domain",
    .timeLimit(.minutes(1)),
    arguments: [PiholeVersion.v5, .v6]
  )
  func overlappingRequests(version: PiholeVersion) async throws {
    let api = MockPiholeAPI(version: version)
    let coordinator = makeCoordinator(service: api, version: version)
    var pending: CheckedContinuation<Void, Never>?
    api.addDomainHandler = { _, _, _ in
      if api.addDomainCallCount == 1 {
        await withCheckedContinuation { pending = $0 }
        return .added
      }
      return .alreadyPresent
    }
    let first = Task { try await coordinator.unblockDomain("example.com", duration: 60) }
    await waitUntil { pending != nil }
    defer { pending?.resume() }

    let duplicate = try await coordinator.unblockDomain("EXAMPLE.COM", duration: 300)
    let permanent = try await coordinator.unblockDomain("EXAMPLE.COM", duration: nil)
    #expect(api.addDomainCallCount == 1, "Duplicates must not reach Pi-hole")
    #expect(duplicate == .inProgress, "A duplicate must not trigger a no-op notification")
    #expect(permanent == .inProgress)

    pending?.resume()
    pending = nil
    #expect(try await first.value == .added)
    api.addDomainHandler = nil
    #expect(try await coordinator.unblockDomain("example.com", duration: 300) == .added)
  }

  @Test("A different domain can unblock while one is running")
  func independentDomains() async throws {
    let api = MockPiholeAPI()
    let coordinator = makeCoordinator(service: api, version: .v6)
    var pending: CheckedContinuation<Void, Never>?
    api.addDomainHandler = { domain, _, _ in
      if domain == "example.com" {
        await withCheckedContinuation { pending = $0 }
      }
      return .added
    }
    let first = Task { try await coordinator.unblockDomain("example.com", duration: 60) }
    await waitUntil { pending != nil }
    defer { pending?.resume() }

    #expect(try await coordinator.unblockDomain("other.com", duration: 60) == .added)
    pending?.resume()
    pending = nil
    _ = try await first.value
  }

  @Test("Failed and cancelled operations allow a subsequent unblock", .timeLimit(.minutes(1)), arguments: [false, true])
  func releaseAfterFailure(cancel: Bool) async throws {
    let api = MockPiholeAPI()
    let coordinator = makeCoordinator(service: api, version: .v6)
    var pending: CheckedContinuation<Void, Never>?
    api.addDomainHandler = { _, _, _ in
      await withCheckedContinuation { pending = $0 }
      try Task.checkCancellation()
      throw ServerError.invalidCredentials
    }
    let first = Task { try await coordinator.unblockDomain("example.com", duration: 60) }
    await waitUntil { pending != nil }
    if cancel { first.cancel() }
    pending?.resume()
    pending = nil
    await #expect(throws: (any Error).self) { try await first.value }

    api.addDomainHandler = nil
    #expect(try await coordinator.unblockDomain("example.com", duration: 60) == .added)
  }
}

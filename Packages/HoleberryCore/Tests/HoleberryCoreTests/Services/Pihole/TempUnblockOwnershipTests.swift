import Defaults
import Foundation
import HoleberryCoreTestSupport
import Testing

@testable import HoleberryCore

@MainActor
@Suite("Temporary unblock ownership")
struct TempUnblockOwnershipTests {
  private func makeCoordinator(
    service: MockPiholeAPI,
    version: PiholeVersion,
    spawner: any BackgroundTaskSpawning = LiveBackgroundTaskSpawner(),
    suite: UserDefaults = TestDefaults.makeSuite(),
    notificationCenter: NotificationCenter = .default
  ) -> DomainUnblockCoordinator {
    let connection = ServerConnection(client: service)
    let coordinator = DomainUnblockCoordinator(
      serverID: service.id,
      connection: connection,
      store: makeTestTempUnblockStore(suite: suite),
      policy: ConcreteDomainUnblockPolicyFactory().makePolicy(for: .pihole(version)),
      notificationCenter: notificationCenter,
      retrySleep: { _ in },
      sleep: { _ in },
      spawner: spawner
    )
    coordinator.start()
    return coordinator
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
    let connection = ServerConnection(client: service)
    let coordinator = DomainUnblockCoordinator(
      serverID: service.id,
      connection: connection,
      store: makeTestTempUnblockStore(suite: suite),
      policy: ConcreteDomainUnblockPolicyFactory().makePolicy(for: .pihole(version)),
      retrySleep: { _ in },
      sleep: sleeper.sleep,
      spawner: spawner
    )
    coordinator.start()
    return coordinator
  }

  private final class PostedDomainsBox: @unchecked Sendable {
    var domains: [String] = []
  }

  @Test("v6 duplicate with a foreign entry reports an existing enabled entry and schedules nothing")
  func v6DuplicateForeign() async throws {
    let mock = MockPiholeAPI()
    mock.addDomainStub = .success(.alreadyPresent)
    mock.getDomainStub = .success(DomainEntry(id: 9, domain: "x.com", type: 0, comment: "user", enabled: true))
    let coordinator = makeCoordinator(service: mock, version: .v6)
    let outcome = try await coordinator.unblockDomain(
      "x.com", duration: 300)
    #expect(outcome == .alreadyPresent(enabled: true))
    #expect(mock.deleteDomainCallCount == 0)
  }

  @Test("v6 duplicate with a disabled entry reports an existing disabled entry")
  func v6DuplicateDisabled() async throws {
    let mock = MockPiholeAPI()
    mock.addDomainStub = .success(.alreadyPresent)
    mock.getDomainStub = .success(DomainEntry(id: 9, domain: "x.com", type: 0, comment: "user", enabled: false))
    let coordinator = makeCoordinator(service: mock, version: .v6)
    let outcome = try await coordinator.unblockDomain(
      "x.com", duration: 300)
    #expect(outcome == .alreadyPresent(enabled: false))
    #expect(mock.deleteDomainCallCount == 0)
  }

  @Test("v6 duplicate carrying our token records the orphan and reports added")
  func v6OrphanToken() async throws {
    let mock = MockPiholeAPI()
    mock.addDomainStub = .success(.alreadyPresent)
    mock.getDomainHandler = { [weak mock] domain in
      DomainEntry(id: 9, domain: domain, type: 0, comment: mock?.addDomainLastComment, enabled: true)
    }
    let suite = TestDefaults.makeSuite()
    let sleeper = SleepRecorder()
    defer { sleeper.cancelAll() }
    let coordinator = makeParkingCoordinator(service: mock, version: .v6, sleeper: sleeper, suite: suite)
    let outcome = try await coordinator.unblockDomain(
      "x.com", duration: 300)
    #expect(outcome == .added)
    let records = Defaults[.tempUnblocks(for: mock.id, suite: suite)]
    #expect(records.count == 1)
    #expect(records.first?.uuid == mock.addDomainLastComment)
    #expect(mock.addDomainCallCount == 1)
    #expect(mock.getDomainCallCount == 1)
  }

  @Test("v6 re-unblock of our own record renews the timer")
  func v6Renew() async throws {
    let mock = MockPiholeAPI()
    mock.addDomainStub = .success(.added)
    let suite = TestDefaults.makeSuite()
    let sleeper = SleepRecorder()
    defer { sleeper.cancelAll() }
    let coordinator = makeParkingCoordinator(service: mock, version: .v6, sleeper: sleeper, suite: suite)
    _ = try await coordinator.unblockDomain(
      "x.com", duration: 300)
    #expect(Defaults[.tempUnblocks(for: mock.id, suite: suite)].count == 1)

    let originalToken = try #require(mock.addDomainLastComment)
    mock.addDomainStub = .success(.alreadyPresent)
    mock.getDomainStub = .success(
      DomainEntry(id: 9, domain: "x.com", type: 0, comment: originalToken, enabled: true))
    let outcome = try await coordinator.unblockDomain(
      "x.com", duration: 300)
    #expect(outcome == .renewed)
    let records = Defaults[.tempUnblocks(for: mock.id, suite: suite)]
    #expect(records.count == 1)
    #expect(records.first?.uuid == originalToken)
    #expect(mock.addDomainComments.count == 2)
    #expect(mock.addDomainComments[0] != mock.addDomainComments[1])
  }

  @Test("v6 indefinite on our own record promotes it")
  func v6Promote() async throws {
    let mock = MockPiholeAPI()
    mock.addDomainStub = .success(.added)
    let suite = TestDefaults.makeSuite()
    let sleeper = SleepRecorder()
    defer { sleeper.cancelAll() }
    let coordinator = makeParkingCoordinator(service: mock, version: .v6, sleeper: sleeper, suite: suite)
    _ = try await coordinator.unblockDomain(
      "x.com", duration: 300)

    let originalToken = try #require(mock.addDomainLastComment)
    mock.addDomainStub = .success(.alreadyPresent)
    mock.getDomainStub = .success(
      DomainEntry(id: 9, domain: "x.com", type: 0, comment: originalToken, enabled: true))
    let outcome = try await coordinator.unblockDomain(
      "x.com", duration: nil)
    #expect(outcome == .promoted)
    #expect(mock.addDomainComments.count == 2)
    #expect(mock.addDomainComments[0] == originalToken)
    #expect(mock.addDomainComments[1] == "via holeberryapp.com")
    #expect(Defaults[.tempUnblocks(for: mock.id, suite: suite)].isEmpty)
  }

  @Test("v6 400 triggers exactly one read-back and classifies")
  func v6FallbackReadBack() async throws {
    let mock = MockPiholeAPI()
    mock.addDomainStub = .failure(ServerError.server(400, #"{"error":{"key":"database_error"}}"#))
    mock.getDomainStub = .success(DomainEntry(id: 3, domain: "x.com", type: 0, comment: "user", enabled: true))
    let coordinator = makeCoordinator(service: mock, version: .v6)
    #expect(
      try await coordinator.unblockDomain("x.com", duration: 60)
        == .alreadyPresent(enabled: true))
    #expect(mock.getDomainCallCount == 1)
  }

  @Test("v6 400 with an empty read-back rethrows the original error")
  func v6FallbackRethrows() async throws {
    let mock = MockPiholeAPI()
    mock.addDomainStub = .failure(ServerError.server(400, "database_error"))
    mock.getDomainStub = .success(nil)
    let coordinator = makeCoordinator(service: mock, version: .v6)
    await #expect(throws: ServerError.server(400, "database_error")) {
      _ = try await coordinator.unblockDomain("x.com", duration: 60)
    }
    #expect(mock.addDomainCallCount == 1)
    #expect(mock.getDomainCallCount == 1)
  }

  @Test("expiry: a foreign comment skips the delete and sends no notification")
  func expiryForeignCommentSkipsDelete() async throws {
    let mock = MockPiholeAPI()
    mock.addDomainStub = .success(.added)
    mock.getDomainStub = .success(DomainEntry(id: 9, domain: "x.com", type: 0, comment: "user", enabled: true))

    let suite = TestDefaults.makeSuite()
    let center = NotificationCenter()
    let posted = PostedDomainsBox()
    let token = center.addObserver(forName: .domainUnblockExpired, object: nil, queue: nil) { notification in
      if let domain = notification.userInfo?["domain"] as? String {
        posted.domains.append(domain)
      }
    }
    defer { center.removeObserver(token) }

    let tasks = TrackingTaskSpawner()
    let coordinator = makeCoordinator(
      service: mock, version: .v6, spawner: tasks, suite: suite, notificationCenter: center)
    _ = try await coordinator.unblockDomain(
      "x.com", duration: 0.5)

    await tasks.waitUntilIdle()
    #expect(
      Defaults[.tempUnblocks(for: mock.id, suite: suite)].isEmpty,
      "Record should be dropped after a not-ours expiry")
    #expect(mock.deleteDomainCallCount == 0, "A foreign entry must never be deleted")
    #expect(posted.domains.isEmpty, "A foreign entry must not claim 'blocked again'")
    withExtendedLifetime(coordinator) {}
  }

  @Test("expiry: our comment deletes and notifies")
  func expiryOurCommentDeletes() async throws {
    let mock = MockPiholeAPI()
    mock.addDomainStub = .success(.added)
    mock.getDomainHandler = { [weak mock] domain in
      DomainEntry(id: 42, domain: domain, type: 0, comment: mock?.addDomainLastComment, enabled: true)
    }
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
    let coordinator = makeCoordinator(
      service: mock, version: .v6, spawner: tasks, notificationCenter: center)
    _ = try await coordinator.unblockDomain(
      "x.com", duration: 0.5)

    await tasks.waitUntilIdle()
    #expect(mock.deleteDomainCallCount == 1, "Our own entry must be deleted")
    #expect(posted.domains.contains("x.com"), "The user is told the unblock ended")
    withExtendedLifetime(coordinator) {}
  }

  @Test("expiry: entry already absent finalizes without delete")
  func expiryAbsentFinalizes() async throws {
    let mock = MockPiholeAPI()
    mock.addDomainStub = .success(.added)
    mock.getDomainStub = .success(nil)

    let suite = TestDefaults.makeSuite()
    let tasks = TrackingTaskSpawner()
    let coordinator = makeCoordinator(service: mock, version: .v6, spawner: tasks, suite: suite)
    _ = try await coordinator.unblockDomain(
      "x.com", duration: 0.5)

    await tasks.waitUntilIdle()
    #expect(Defaults[.tempUnblocks(for: mock.id, suite: suite)].isEmpty)
    #expect(mock.deleteDomainCallCount == 0)
    withExtendedLifetime(coordinator) {}
  }

  @Test("expiry: delete 404 finalizes")
  func expiry404Finalizes() async throws {
    let mock = MockPiholeAPI()
    mock.addDomainStub = .success(.added)
    mock.getDomainHandler = { [weak mock] domain in
      DomainEntry(id: 42, domain: domain, type: 0, comment: mock?.addDomainLastComment, enabled: true)
    }
    mock.deleteDomainStub = .failure(ServerError.server(404, ""))

    let suite = TestDefaults.makeSuite()
    let center = NotificationCenter()
    let posted = PostedDomainsBox()
    let token = center.addObserver(forName: .domainUnblockExpired, object: nil, queue: nil) { notification in
      if let domain = notification.userInfo?["domain"] as? String {
        posted.domains.append(domain)
      }
    }
    defer { center.removeObserver(token) }

    let tasks = TrackingTaskSpawner()
    let coordinator = makeCoordinator(
      service: mock, version: .v6, spawner: tasks, suite: suite, notificationCenter: center)
    _ = try await coordinator.unblockDomain(
      "x.com", duration: 0.5)

    await tasks.waitUntilIdle()
    #expect(
      Defaults[.tempUnblocks(for: mock.id, suite: suite)].isEmpty,
      "A 404 means the entry is already gone — finalize, do not retry")
    #expect(posted.domains.contains("x.com"))
    withExtendedLifetime(coordinator) {}
  }

  @Test("expiry: v5 ignores ownership")
  func expiryV5DeletesWithoutComment() async throws {
    let mock = MockPiholeAPI(version: .v5)
    mock.getDomainsStub = .success([DomainEntry(id: 1, domain: "x.com", type: 0, comment: nil)])
    mock.getDomainStub = .success(DomainEntry(id: 1, domain: "x.com", type: 0, comment: nil, enabled: true))
    mock.deleteDomainStub = .success(())

    let suite = TestDefaults.makeSuite()
    Defaults[.tempUnblocks(for: mock.id, suite: suite)] = [
      TempUnblockRecord(domain: "x.com", uuid: "uuid-v5", startDateUTC: Date(), durationSeconds: 0.5)
    ]

    let tasks = TrackingTaskSpawner()
    let coordinator = makeCoordinator(service: mock, version: .v5, spawner: tasks, suite: suite)

    await tasks.waitUntilIdle()
    #expect(
      mock.deleteDomainCallCount == 1,
      "v5 has no ownership marker — the allow entry is deleted as today, but typed")
    withExtendedLifetime(coordinator) {}
  }
}

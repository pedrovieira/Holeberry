import Foundation
import HoleberryCoreTestSupport
import Testing

@testable import HoleberryCore

private final class PostedDomainsBox: @unchecked Sendable {
  var values: [String] = []
}

@MainActor
@Suite("DomainUnblockCoordinator offline")
struct DomainUnblockCoordinatorOfflineTests {
  private func makeStartedCoordinator(
    service: MockPiholeAPI,
    store: any TempUnblockStoring,
    reachability: MockNetworkReachabilityMonitor,
    notificationCenter: NotificationCenter = .default,
    sleep: @escaping (TimeInterval) async throws -> Void,
    spawner: any BackgroundTaskSpawning = LiveBackgroundTaskSpawner()
  ) -> DomainUnblockCoordinator {
    let coordinator = DomainUnblockCoordinator(
      serverID: service.id,
      connection: ServerConnection(client: service),
      reachability: reachability,
      store: store,
      policy: ConcreteDomainUnblockPolicyFactory().makePolicy(for: .pihole(service.version)),
      notificationCenter: notificationCenter,
      retrySleep: { _ in },
      sleep: sleep,
      spawner: spawner
    )
    coordinator.start()
    return coordinator
  }

  @Test("an unblock that expires offline waits without a retry step")
  func expiryOfflineWaitsWithoutRetryStep() async throws {
    let mock = MockPiholeAPI()
    mock.addDomainStub = .success(.added)
    let store = MockTempUnblockStore()
    let reachability = MockNetworkReachabilityMonitor()
    let sleeper = SleepRecorder()
    defer { sleeper.cancelAll() }
    let tasks = TrackingTaskSpawner()
    let coordinator = makeStartedCoordinator(
      service: mock,
      store: store,
      reachability: reachability,
      sleep: sleeper.sleep,
      spawner: tasks
    )
    defer { coordinator.stop() }

    try await coordinator.unblockDomain("test.com", duration: 300)
    let expiry = await sleeper.nextSleep()
    reachability.send(.lost)
    expiry.resume()
    await settle()
    sleeper.cancelAll()
    await tasks.waitUntilIdle()

    #expect(mock.getDomainCallCount == 0)
    #expect(mock.deleteDomainCallCount == 0)
    let record = store.temporaryUnblocks[mock.id]?.first
    #expect(record?.pendingRemoval == true)
    #expect(record?.retryCount == 0)
    #expect(sleeper.callCount == 1)
  }

  @Test("the network returning removes a waiting unblock at once")
  func networkReturningRemovesWaitingUnblockAtOnce() async throws {
    let mock = MockPiholeAPI()
    mock.addDomainStub = .success(.added)
    mock.deleteDomainStub = .success(())
    mock.getDomainHandler = { [weak mock] domain in
      DomainEntry(id: 1, domain: domain, type: 0, comment: mock?.addDomainLastComment, enabled: true)
    }
    let store = MockTempUnblockStore()
    let reachability = MockNetworkReachabilityMonitor()
    let sleeper = SleepRecorder()
    defer { sleeper.cancelAll() }
    let tasks = TrackingTaskSpawner()
    let center = NotificationCenter()
    let posted = PostedDomainsBox()
    let observer = center.addObserver(forName: .domainUnblockExpired, object: nil, queue: nil) { notification in
      if let domain = notification.userInfo?["domain"] as? String {
        posted.values.append(domain)
      }
    }
    defer { center.removeObserver(observer) }
    let coordinator = makeStartedCoordinator(
      service: mock,
      store: store,
      reachability: reachability,
      notificationCenter: center,
      sleep: sleeper.sleep,
      spawner: tasks
    )
    defer { coordinator.stop() }

    try await coordinator.unblockDomain("test.com", duration: 300)
    let expiry = await sleeper.nextSleep()
    reachability.send(.lost)
    expiry.resume()
    await settle()
    sleeper.cancelAll()
    await tasks.waitUntilIdle()
    #expect(store.temporaryUnblocks[mock.id]?.first?.pendingRemoval == true)

    reachability.send(.available)
    await settle()
    sleeper.cancelAll()
    await tasks.waitUntilIdle()

    #expect(mock.deleteDomainCallCount == 1)
    #expect(mock.getDomainCallCount == 1)
    #expect(sleeper.callCount == 1)
    #expect(store.temporaryUnblocks[mock.id]?.isEmpty == true)
    #expect(posted.values == ["test.com"])
  }

  @Test("a removal that fails during a network loss uses no retry step")
  func removalFailureDuringNetworkLossUsesNoRetryStep() async throws {
    let mock = MockPiholeAPI()
    mock.addDomainStub = .success(.added)
    mock.deleteDomainStub = .failure(ServerError.network("offline"))
    let reachability = MockNetworkReachabilityMonitor()
    mock.getDomainHandler = { [weak mock] domain in
      reachability.send(.lost)
      return DomainEntry(id: 1, domain: domain, type: 0, comment: mock?.addDomainLastComment, enabled: true)
    }
    let store = MockTempUnblockStore()
    let sleeper = SleepRecorder()
    defer { sleeper.cancelAll() }
    let tasks = TrackingTaskSpawner()
    let coordinator = makeStartedCoordinator(
      service: mock,
      store: store,
      reachability: reachability,
      sleep: sleeper.sleep,
      spawner: tasks
    )
    defer { coordinator.stop() }

    try await coordinator.unblockDomain("test.com", duration: 300)
    let expiry = await sleeper.nextSleep()
    expiry.resume()
    await settle()
    sleeper.cancelAll()
    await tasks.waitUntilIdle()

    let record = store.temporaryUnblocks[mock.id]?.first
    #expect(record?.pendingRemoval == true)
    #expect(record?.retryCount == 0)
    #expect(sleeper.callCount == 1)
    #expect(mock.getDomainCallCount == 1)
    #expect(mock.deleteDomainCallCount == 1)
  }

  @Test("a removal that fails across a drop and return retries at once")
  func removalFailureAcrossDropAndReturnRetriesAtOnce() async throws {
    let mock = MockPiholeAPI()
    mock.addDomainStub = .success(.added)
    let reachability = MockNetworkReachabilityMonitor()
    var getCalls = 0
    mock.getDomainHandler = { [weak mock] domain in
      getCalls += 1
      if getCalls == 1 {
        reachability.send(.lost)
        reachability.send(.available)
      }
      return DomainEntry(id: 1, domain: domain, type: 0, comment: mock?.addDomainLastComment, enabled: true)
    }
    var deleteCalls = 0
    mock.deleteDomainHandler = { _, _ in
      deleteCalls += 1
      if deleteCalls == 1 {
        throw ServerError.network("lost")
      }
    }
    let store = MockTempUnblockStore()
    let sleeper = SleepRecorder()
    defer { sleeper.cancelAll() }
    let tasks = TrackingTaskSpawner()
    let coordinator = makeStartedCoordinator(
      service: mock,
      store: store,
      reachability: reachability,
      sleep: sleeper.sleep,
      spawner: tasks
    )
    defer { coordinator.stop() }

    try await coordinator.unblockDomain("test.com", duration: 300)
    let expiry = await sleeper.nextSleep()
    expiry.resume()
    await waitUntil { mock.deleteDomainCallCount == 2 }
    sleeper.cancelAll()
    await tasks.waitUntilIdle()

    #expect(store.temporaryUnblocks[mock.id]?.isEmpty == true)
    #expect(sleeper.callCount == 1)
  }

  @Test("the network returning replaces a running backoff")
  func networkReturningReplacesRunningBackoff() async throws {
    let mock = MockPiholeAPI()
    mock.addDomainStub = .success(.added)
    mock.getDomainHandler = { [weak mock] domain in
      DomainEntry(id: 1, domain: domain, type: 0, comment: mock?.addDomainLastComment, enabled: true)
    }
    var deleteCalls = 0
    mock.deleteDomainHandler = { _, _ in
      deleteCalls += 1
      if deleteCalls == 1 {
        throw ServerError.network("blip")
      }
    }
    let store = MockTempUnblockStore()
    let reachability = MockNetworkReachabilityMonitor()
    let sleeper = SleepRecorder()
    defer { sleeper.cancelAll() }
    let tasks = TrackingTaskSpawner()
    let coordinator = makeStartedCoordinator(
      service: mock,
      store: store,
      reachability: reachability,
      sleep: sleeper.sleep,
      spawner: tasks
    )
    defer { coordinator.stop() }

    try await coordinator.unblockDomain("test.com", duration: 300)
    await sleeper.nextSleep().resume()
    let backoff = await sleeper.nextSleep()
    #expect(backoff.duration == 30)
    #expect(store.temporaryUnblocks[mock.id]?.first?.retryCount == 1)

    reachability.send(.available)
    await waitUntil { mock.deleteDomainCallCount == 2 }
    sleeper.cancelAll()
    await tasks.waitUntilIdle()

    #expect(store.temporaryUnblocks[mock.id]?.isEmpty == true)
    #expect(sleeper.callCount == 2)
  }

  @Test("an online failure after the network returns continues the backoff")
  func onlineFailureAfterNetworkReturnContinuesBackoff() async throws {
    let mock = MockPiholeAPI()
    mock.addDomainStub = .success(.added)
    mock.getDomainHandler = { [weak mock] domain in
      DomainEntry(id: 1, domain: domain, type: 0, comment: mock?.addDomainLastComment, enabled: true)
    }
    mock.deleteDomainStub = .failure(ServerError.network("down"))
    let store = MockTempUnblockStore()
    let reachability = MockNetworkReachabilityMonitor()
    let sleeper = SleepRecorder()
    defer { sleeper.cancelAll() }
    let tasks = TrackingTaskSpawner()
    let coordinator = makeStartedCoordinator(
      service: mock,
      store: store,
      reachability: reachability,
      sleep: sleeper.sleep,
      spawner: tasks
    )
    defer { coordinator.stop() }

    try await coordinator.unblockDomain("test.com", duration: 300)
    await sleeper.nextSleep().resume()
    let firstBackoff = await sleeper.nextSleep()
    #expect(firstBackoff.duration == 30)
    #expect(store.temporaryUnblocks[mock.id]?.first?.retryCount == 1)

    reachability.send(.available)
    let nextBackoff = await sleeper.nextSleep()
    #expect(nextBackoff.duration == 120)
    #expect(store.temporaryUnblocks[mock.id]?.first?.retryCount == 2)
    nextBackoff.cancel()
    await tasks.waitUntilIdle()
  }

  @Test("the network returning leaves unexpired unblocks alone")
  func networkReturningLeavesUnexpiredUnblocksAlone() async throws {
    let mock = MockPiholeAPI()
    mock.addDomainStub = .success(.added)
    let store = MockTempUnblockStore()
    let reachability = MockNetworkReachabilityMonitor()
    let sleeper = SleepRecorder()
    defer { sleeper.cancelAll() }
    let tasks = TrackingTaskSpawner()
    let coordinator = makeStartedCoordinator(
      service: mock,
      store: store,
      reachability: reachability,
      sleep: sleeper.sleep,
      spawner: tasks
    )
    defer { coordinator.stop() }

    try await coordinator.unblockDomain("test.com", duration: 300)
    _ = await sleeper.nextSleep()

    reachability.send(.lost)
    reachability.send(.available)
    await settle()

    #expect(mock.getDomainCallCount == 0)
    #expect(mock.deleteDomainCallCount == 0)
    #expect(sleeper.callCount == 1)
    #expect(store.temporaryUnblocks[mock.id]?.first?.pendingRemoval == false)
    sleeper.cancelAll()
    await settle()
  }

  @Test("a waiting unblock is removed after a relaunch")
  func waitingUnblockRemovedAfterRelaunch() async throws {
    let mock = MockPiholeAPI()
    mock.getDomainsStub = .failure(ServerError.network("offline"))
    mock.getDomainHandler = { domain in
      DomainEntry(id: 1, domain: domain, type: 0, comment: "uuid-waiting", enabled: true)
    }
    mock.deleteDomainStub = .success(())
    let store = MockTempUnblockStore()
    store.temporaryUnblocks[mock.id] = [
      TempUnblockRecord(
        domain: "test.com",
        uuid: "uuid-waiting",
        startDateUTC: Date(),
        durationSeconds: 300,
        pendingRemoval: true
      )
    ]
    let reachability = MockNetworkReachabilityMonitor(isConnected: false)
    let tasks = TrackingTaskSpawner()
    let coordinator = makeStartedCoordinator(
      service: mock,
      store: store,
      reachability: reachability,
      sleep: { _ in },
      spawner: tasks
    )
    defer { coordinator.stop() }
    await tasks.waitUntilIdle()
    #expect(mock.deleteDomainCallCount == 0)

    reachability.send(.available)
    await tasks.waitUntilIdle()

    #expect(mock.deleteDomainCallCount == 1)
    #expect(mock.getDomainCallCount == 1)
    #expect(store.temporaryUnblocks[mock.id]?.isEmpty == true)
  }

  @Test("a stopped coordinator ignores the network returning")
  func stoppedCoordinatorIgnoresNetworkReturning() async {
    let mock = MockPiholeAPI()
    mock.getDomainsStub = .failure(ServerError.network("offline"))
    let store = MockTempUnblockStore()
    store.temporaryUnblocks[mock.id] = [
      TempUnblockRecord(
        domain: "test.com",
        uuid: "uuid-stopped",
        startDateUTC: Date(),
        durationSeconds: 300,
        pendingRemoval: true
      )
    ]
    let reachability = MockNetworkReachabilityMonitor(isConnected: false)
    let tasks = TrackingTaskSpawner()
    let coordinator = makeStartedCoordinator(
      service: mock,
      store: store,
      reachability: reachability,
      sleep: { _ in },
      spawner: tasks
    )
    await tasks.waitUntilIdle()
    coordinator.stop()

    reachability.send(.available)
    await settle()

    #expect(mock.getDomainCallCount == 0)
    #expect(mock.deleteDomainCallCount == 0)
  }
}

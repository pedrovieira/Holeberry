import Foundation
import HoleberryCoreTestSupport
import Testing

@testable import HoleberryCore

@MainActor
@Suite("ServerStatusPoller offline")
struct ServerStatusPollerOfflineTests {
  private func makePoller(
    serverOperator: MockServerOperator,
    scheduler: any PollScheduler,
    reachability: MockNetworkReachabilityMonitor,
    networkInterface: MockLocalIPAddressResolver = MockLocalIPAddressResolver(),
    timer: TimerManager = TimerManager(),
    sleep: @escaping (TimeInterval) async throws -> Void = { _ in },
    pollDeadlineSleep: @escaping (TimeInterval) async throws -> Void = {
      try await sleepForSeconds($0)
    }
  ) -> ServerStatusPoller {
    ServerStatusPoller(
      serverOperator: serverOperator,
      networkInterface: networkInterface,
      reachability: reachability,
      pollingInterval: 3600,
      defaultsSuite: TestDefaults.makeSuite(),
      scheduler: scheduler,
      timerManager: timer,
      gravityUpdater: MockGravityUpdater(),
      sleep: sleep,
      pollDeadlineSleep: pollDeadlineSleep
    )
  }

  @Test("losing the network stops the poll loop")
  func losingNetworkStopsPollLoop() {
    let id = UUID()
    let serverOperator = MockServerOperator()
    serverOperator.servers = [ServerConfig(id: id, url: "http://a.local", version: .v6)]
    serverOperator.getBlockingStatusStub = [id: .success(.enabled)]
    let scheduler = MockPollScheduler()
    let reachability = MockNetworkReachabilityMonitor()
    let poller = makePoller(
      serverOperator: serverOperator,
      scheduler: scheduler,
      reachability: reachability
    )

    poller.startPolling()
    #expect(scheduler.isRunning)

    reachability.send(.lost)

    #expect(!scheduler.isRunning)
  }

  @Test("no poll entry point sends a request while offline")
  func noPollEntryPointSendsRequestWhileOffline() async {
    let id = UUID()
    let serverOperator = MockServerOperator()
    serverOperator.servers = [ServerConfig(id: id, url: "http://a.local", version: .v6)]
    serverOperator.getBlockingStatusStub = [id: .success(.enabled)]
    let scheduler = MockPollScheduler()
    let reachability = MockNetworkReachabilityMonitor()
    let poller = makePoller(
      serverOperator: serverOperator,
      scheduler: scheduler,
      reachability: reachability
    )
    poller.startPolling()
    await scheduler.fireTick()
    #expect(serverOperator.getBlockingStatusCallCount == 1)

    reachability.send(.lost)
    poller.startPolling()
    #expect(!scheduler.isRunning)
    poller.pollNow()
    #expect(!scheduler.isRunning)
    await scheduler.fireTick()
    serverOperator.servers = [ServerConfig(id: id, url: "http://b.local", version: .v6)]
    await settle()

    #expect(serverOperator.getBlockingStatusCallCount == 1)
  }

  @Test("the network returning polls at once and restarts the loop")
  func networkReturningPollsAtOnceAndRestartsLoop() async {
    let id = UUID()
    let serverOperator = MockServerOperator()
    serverOperator.servers = [ServerConfig(id: id, url: "http://a.local", version: .v6)]
    serverOperator.getBlockingStatusStub = [id: .success(.enabled)]
    let scheduler = MockPollScheduler()
    let reachability = MockNetworkReachabilityMonitor()
    let poller = makePoller(
      serverOperator: serverOperator,
      scheduler: scheduler,
      reachability: reachability
    )
    poller.startPolling()
    reachability.send(.lost)

    reachability.send(.available)

    #expect(scheduler.isRunning)
    #expect(scheduler.lastInterval == 3600)
    await scheduler.fireTick()
    #expect(serverOperator.getBlockingStatusCallCount == 1)
  }

  @Test("a path change while online restarts the loop")
  func pathChangeWhileOnlineRestartsLoop() {
    let id = UUID()
    let serverOperator = MockServerOperator()
    serverOperator.servers = [ServerConfig(id: id, url: "http://a.local", version: .v6)]
    let scheduler = MockPollScheduler()
    let reachability = MockNetworkReachabilityMonitor()
    let poller = makePoller(
      serverOperator: serverOperator,
      scheduler: scheduler,
      reachability: reachability
    )
    poller.startPolling()
    #expect(scheduler.startCount == 1)

    reachability.send(.available)

    #expect(scheduler.startCount == 2)
  }

  @Test("the network returning does not start a poller that was never started")
  func networkReturningDoesNotStartPollerNeverStarted() {
    let id = UUID()
    let serverOperator = MockServerOperator()
    serverOperator.servers = [ServerConfig(id: id, url: "http://a.local", version: .v6)]
    let scheduler = MockPollScheduler()
    let reachability = MockNetworkReachabilityMonitor()
    let poller = makePoller(
      serverOperator: serverOperator,
      scheduler: scheduler,
      reachability: reachability
    )

    withExtendedLifetime(poller) {
      reachability.send(.lost)
      reachability.send(.available)

      #expect(scheduler.startCount == 0)
    }
  }

  @Test("a failure during a network loss keeps the row")
  func failureDuringNetworkLossKeepsRow() async {
    let id = UUID()
    let serverOperator = MockServerOperator()
    serverOperator.servers = [ServerConfig(id: id, url: "http://a.local", version: .v6)]
    serverOperator.getBlockingStatusStub = [id: .success(.enabled)]
    let summary = QuerySummary(totalQueries: 12, totalBlocked: 3)
    serverOperator.getQuerySummaryStub = [id: .success(summary)]
    let scheduler = MockPollScheduler()
    let reachability = MockNetworkReachabilityMonitor()
    let poller = makePoller(
      serverOperator: serverOperator,
      scheduler: scheduler,
      reachability: reachability
    )
    poller.startPolling()
    await scheduler.fireTick()
    #expect(poller.connectionStates[id] == .healthy)

    let gate = CallGate()
    serverOperator.getBlockingStatusGate = {
      reachability.send(.lost)
      await gate.wait()
    }
    serverOperator.getBlockingStatusStub = [id: .failure(.network("lost"))]
    let pollTask = Task { await scheduler.fireTick() }
    await waitUntil { gate.waitingCount == 1 }
    gate.releaseAll()
    await pollTask.value

    #expect(poller.connectionStates[id] == .healthy)
    #expect(poller.connectionStatuses[id] == .connected)
    #expect(poller.blockingStatuses[id] == .enabled)
    #expect(poller.querySummaries[id] == summary)
  }

  @Test("a failure after a path change keeps the row and polls again")
  func failureAfterPathChangeKeepsRowAndPollsAgain() async {
    let id = UUID()
    let serverOperator = MockServerOperator()
    serverOperator.servers = [ServerConfig(id: id, url: "http://a.local", version: .v6)]
    serverOperator.getBlockingStatusStub = [id: .success(.enabled)]
    let scheduler = MockPollScheduler()
    let reachability = MockNetworkReachabilityMonitor()
    let poller = makePoller(
      serverOperator: serverOperator,
      scheduler: scheduler,
      reachability: reachability
    )
    poller.startPolling()
    await scheduler.fireTick()
    #expect(serverOperator.getBlockingStatusCallCount == 1)

    let gate = CallGate()
    let repollGate = CallGate()
    serverOperator.getBlockingStatusGate = {
      reachability.send(.available)
      await gate.wait()
    }
    serverOperator.getBlockingStatusStub = [id: .failure(.network("blip"))]
    let pollTask = Task { await scheduler.fireTick() }
    await waitUntil { gate.waitingCount == 1 }
    serverOperator.getBlockingStatusGate = {
      await repollGate.wait()
    }
    gate.releaseAll()
    await waitUntil { repollGate.waitingCount == 1 }
    serverOperator.getBlockingStatusStub = [id: .success(.enabled)]
    repollGate.releaseAll()
    await pollTask.value

    #expect(poller.connectionStates[id] == .healthy)
    #expect(poller.connectionStatuses[id] == .connected)
    #expect(serverOperator.getBlockingStatusCallCount == 3)
  }

  @Test("a drop and return during one poll keeps polling", .timeLimit(.minutes(1)))
  func dropAndReturnDuringOnePollKeepsPolling() async {
    let id = UUID()
    let serverOperator = MockServerOperator()
    serverOperator.servers = [ServerConfig(id: id, url: "http://a.local", version: .v6)]
    serverOperator.getBlockingStatusStub = [id: .success(.enabled)]
    let reachability = MockNetworkReachabilityMonitor()
    let pollGate = CallGate()
    serverOperator.getBlockingStatusGate = {
      reachability.send(.lost)
      reachability.send(.available)
      await pollGate.wait()
    }
    let sleeper = SleepRecorder()
    let scheduler = TaskPollScheduler(sleep: sleeper.sleep)
    defer {
      scheduler.stop()
      sleeper.cancelAll()
    }
    let poller = makePoller(
      serverOperator: serverOperator,
      scheduler: scheduler,
      reachability: reachability
    )
    poller.startPolling()
    await waitUntil { pollGate.waitingCount == 1 }

    pollGate.releaseAll()
    await waitUntil { serverOperator.getBlockingStatusCallCount == 2 }

    #expect(scheduler.isRunning)
  }

  @Test("the countdown end sends nothing while offline")
  func countdownEndSendsNothingWhileOffline() async {
    let id = UUID()
    let serverOperator = MockServerOperator()
    serverOperator.servers = [ServerConfig(id: id, url: "http://a.local", version: .v6)]
    serverOperator.setBlockingStub = [id: true]
    serverOperator.getBlockingStatusStub = [id: .success(.disabled(.remaining(300)))]
    let timer = TimerManager()
    let reachability = MockNetworkReachabilityMonitor()
    let poller = makePoller(
      serverOperator: serverOperator,
      scheduler: MockPollScheduler(),
      reachability: reachability,
      timer: timer
    )
    await poller.applyBlockingChange(enabled: false, duration: 0)
    #expect(timer.isRunning)

    reachability.send(.lost)
    timer.countdownTick()
    await settle()

    #expect(serverOperator.getBlockingStatusCallCount == 0)
    #expect(timer.isRunning == false)
  }

  @Test("a drop during the countdown-end re-check does not restart the countdown")
  func dropDuringCountdownEndRecheckDoesNotRestartCountdown() async {
    let id = UUID()
    let serverOperator = MockServerOperator()
    serverOperator.servers = [ServerConfig(id: id, url: "http://a.local", version: .v6)]
    serverOperator.setBlockingStub = [id: true]
    serverOperator.getBlockingStatusStub = [id: .success(.disabled(.remaining(300)))]
    let timer = TimerManager()
    let reachability = MockNetworkReachabilityMonitor()
    let poller = makePoller(
      serverOperator: serverOperator,
      scheduler: MockPollScheduler(),
      reachability: reachability,
      timer: timer
    )
    await poller.applyBlockingChange(enabled: false, duration: 0)
    let gate = CallGate()
    serverOperator.getBlockingStatusGate = {
      reachability.send(.lost)
      await gate.wait()
    }

    timer.countdownTick()
    await waitUntil { gate.waitingCount == 1 }
    gate.releaseAll()
    await waitUntil { poller.blockingStatuses[id] == .disabled(.remaining(300)) }

    #expect(timer.isRunning == false)
  }

  @Test("a failed blocking change while offline keeps the row")
  func failedBlockingChangeWhileOfflineKeepsRow() async {
    let id = UUID()
    let serverOperator = MockServerOperator()
    serverOperator.servers = [ServerConfig(id: id, url: "http://a.local", version: .v6)]
    serverOperator.getBlockingStatusStub = [id: .success(.enabled)]
    let scheduler = MockPollScheduler()
    let reachability = MockNetworkReachabilityMonitor()
    let poller = makePoller(
      serverOperator: serverOperator,
      scheduler: scheduler,
      reachability: reachability
    )
    poller.startPolling()
    await scheduler.fireTick()
    reachability.send(.lost)
    serverOperator.setBlockingStub = [id: false]

    let results = await poller.applyBlockingChange(enabled: false, duration: nil)

    #expect(results[id] == false)
    #expect(poller.connectionStates[id] == .healthy)
    #expect(poller.connectionStatuses[id] == .connected)
    #expect(poller.blockingStatuses[id] == .enabled)
  }

  @Test("an interrupted manual re-enable is not reported as automatic")
  func interruptedManualReenableIsNotReportedAsAutomatic() async {
    let id = UUID()
    let serverOperator = MockServerOperator()
    serverOperator.servers = [ServerConfig(id: id, url: "http://a.local", version: .v6)]
    serverOperator.setBlockingStub = [id: true]
    serverOperator.getBlockingStatusStub = [id: .success(.disabled(.indefinite))]
    let scheduler = MockPollScheduler()
    let reachability = MockNetworkReachabilityMonitor()
    let poller = makePoller(
      serverOperator: serverOperator,
      scheduler: scheduler,
      reachability: reachability
    )
    var fired = false
    poller.onBlockingRestoredAutomatically = { _ in fired = true }
    poller.startPolling()

    await poller.applyBlockingChange(enabled: false, duration: nil)
    #expect(poller.blockingStatuses[id] == .disabled(.indefinite))

    serverOperator.setBlockingStub = [id: false]
    serverOperator.setBlockingGate = {
      reachability.send(.lost)
    }
    await poller.applyBlockingChange(enabled: true, duration: nil)

    #expect(poller.connectionStates[id] == .healthy)
    #expect(poller.blockingStatuses[id] == nil)

    reachability.send(.available)
    serverOperator.getBlockingStatusStub = [id: .success(.enabled)]
    await scheduler.fireTick()

    #expect(fired == false)
    #expect(poller.blockingStatuses[id] == .enabled)
  }

  @Test("refreshServer keeps the row while offline")
  func refreshServerKeepsRowWhileOffline() async {
    let id = UUID()
    let serverOperator = MockServerOperator()
    serverOperator.servers = [ServerConfig(id: id, url: "http://a.local", version: .v6)]
    serverOperator.getBlockingStatusStub = [id: .success(.enabled)]
    let scheduler = MockPollScheduler()
    let reachability = MockNetworkReachabilityMonitor()
    let poller = makePoller(
      serverOperator: serverOperator,
      scheduler: scheduler,
      reachability: reachability
    )
    poller.startPolling()
    await scheduler.fireTick()
    reachability.send(.lost)
    serverOperator.checkServerStub = [id: .failure(.network("offline"))]

    let result = await poller.refreshServer(id: id)

    #expect(result == .healthy)
    #expect(poller.connectionStates[id] == .healthy)
    #expect(poller.connectionStatuses[id] == .connected)
    #expect(poller.blockingStatuses[id] == .enabled)
  }

  @Test("removing the last server while offline clears the state")
  func removingLastServerWhileOfflineClearsState() async {
    let id = UUID()
    let serverOperator = MockServerOperator()
    serverOperator.servers = [ServerConfig(id: id, url: "http://a.local", version: .v6)]
    serverOperator.getBlockingStatusStub = [id: .success(.disabled(.indefinite))]
    serverOperator.getRecentBlockedStub = .success([
      BlockedDomain(domain: "ads.com", timestamp: Date(), fromClientIp: "1.1.1.1")
    ])
    let timer = TimerManager()
    let scheduler = MockPollScheduler()
    let reachability = MockNetworkReachabilityMonitor()
    let networkInterface = MockLocalIPAddressResolver()
    networkInterface.stubbedIP = "192.168.1.67"
    let poller = makePoller(
      serverOperator: serverOperator,
      scheduler: scheduler,
      reachability: reachability,
      networkInterface: networkInterface,
      timer: timer
    )
    poller.startPolling()
    await scheduler.fireTick()
    #expect(timer.isRunning)
    #expect(poller.recentBlocked.count == 1)

    reachability.send(.lost)
    serverOperator.servers = []

    await waitUntil { poller.recentBlocked.isEmpty && !timer.isRunning }
    #expect(poller.recentBlocked.isEmpty)
    #expect(timer.isRunning == false)
  }

  @Test("losing the network keeps the recently blocked list")
  func losingNetworkKeepsRecentlyBlockedList() async {
    let id = UUID()
    let serverOperator = MockServerOperator()
    serverOperator.servers = [ServerConfig(id: id, url: "http://a.local", version: .v6)]
    serverOperator.getBlockingStatusStub = [id: .success(.enabled)]
    serverOperator.getRecentBlockedStub = .success([
      BlockedDomain(domain: "ads.com", timestamp: Date(), fromClientIp: "192.168.1.67")
    ])
    let scheduler = MockPollScheduler()
    let reachability = MockNetworkReachabilityMonitor()
    let networkInterface = MockLocalIPAddressResolver()
    networkInterface.stubbedIP = "192.168.1.67"
    let poller = makePoller(
      serverOperator: serverOperator,
      scheduler: scheduler,
      reachability: reachability,
      networkInterface: networkInterface
    )
    poller.startPolling()
    await scheduler.fireTick()
    #expect(poller.recentBlocked.map(\.domain) == ["ads.com"])

    let gate = CallGate()
    serverOperator.getQuerySummaryResponses = [
      [id: .success(QuerySummary(totalQueries: 0, totalBlocked: 0))]
    ]
    serverOperator.getQuerySummaryGate = {
      networkInterface.stubbedIP = nil
      reachability.send(.lost)
      await gate.wait()
    }
    let pollTask = Task { await scheduler.fireTick() }
    await waitUntil { gate.waitingCount == 1 }
    gate.releaseAll()
    await pollTask.value

    #expect(poller.recentBlocked.map(\.domain) == ["ads.com"])
    #expect(serverOperator.getRecentBlockedCallCount == 1)
  }

  @Test("a network loss during the recently blocked request keeps the list")
  func networkLossDuringRecentBlockedKeepsList() async {
    let id = UUID()
    let serverOperator = MockServerOperator()
    serverOperator.servers = [ServerConfig(id: id, url: "http://a.local", version: .v6)]
    serverOperator.getBlockingStatusStub = [id: .success(.enabled)]
    serverOperator.getRecentBlockedStub = .success([
      BlockedDomain(domain: "ads.com", timestamp: Date(), fromClientIp: "192.168.1.67")
    ])
    let scheduler = MockPollScheduler()
    let reachability = MockNetworkReachabilityMonitor()
    let networkInterface = MockLocalIPAddressResolver()
    networkInterface.stubbedIP = "192.168.1.67"
    let poller = makePoller(
      serverOperator: serverOperator,
      scheduler: scheduler,
      reachability: reachability,
      networkInterface: networkInterface
    )
    poller.startPolling()
    await scheduler.fireTick()
    #expect(poller.recentBlocked.map(\.domain) == ["ads.com"])

    serverOperator.getRecentBlockedStub = .success([])
    serverOperator.getRecentBlockedGate = {
      reachability.send(.lost)
    }
    await scheduler.fireTick()

    #expect(poller.recentBlocked.map(\.domain) == ["ads.com"])
  }
}

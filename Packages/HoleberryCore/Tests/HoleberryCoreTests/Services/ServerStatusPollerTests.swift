import Combine
import Defaults
import Foundation
import HoleberryCoreTestSupport
import Testing

@testable import HoleberryCore

/// Default re-check sleeper: a test that reaches the re-check must inject its own.
private func unexpectedRecheckSleep(_ duration: TimeInterval) async throws {
  Issue.record("unexpected re-check sleep of \(duration) s; inject `sleep:` in this test")
}

@MainActor
@Suite("ServerStatusPoller")
struct ServerStatusPollerTests {
  private let serverOperator = MockServerOperator()
  private let mockNetwork = MockLocalIPAddressResolver()
  private let scheduler = MockPollScheduler()
  private let testSuite = TestDefaults.makeSuite()
  private let deadlineSleeper = SleepRecorder()

  /// Creates a poller wired to the mocks above.
  ///
  /// Configure `serverOperator.servers` BEFORE calling this unless the test exercises
  /// the `$servers` sink: the subscription drops the initial emission, so
  /// pre-seeding servers prevents an unexpected sink-triggered poll.
  private func makePoller(
    gravityUpdater: any GravityUpdating = MockGravityUpdater(),
    pollTimeout: TimeInterval = 60,
    pollDeadlineSleep: ((TimeInterval) async throws -> Void)? = nil,
    now: (() -> ContinuousClock.Instant)? = nil
  ) -> ServerStatusPoller {
    let fixedInstant = ContinuousClock.now
    return ServerStatusPoller(
      serverOperator: serverOperator,
      networkInterface: mockNetwork,
      pollingInterval: 3600,
      defaultsSuite: testSuite,
      scheduler: scheduler,
      timerManager: TimerManager(),
      gravityUpdater: gravityUpdater,
      sleep: unexpectedRecheckSleep,
      pollTimeout: pollTimeout,
      pollDeadlineSleep: pollDeadlineSleep ?? deadlineSleeper.sleep,
      now: now ?? { fixedInstant }
    )
  }

  /// Configures two v6 servers on `serverOperator` and returns their IDs.
  private func configureTwoV6Servers() -> (idA: UUID, idB: UUID) {
    let idA = UUID()
    let idB = UUID()
    serverOperator.servers = [
      ServerConfig(id: idA, url: "http://a.local", version: .v6),
      ServerConfig(id: idB, url: "http://b.local", version: .v6)
    ]
    return (idA, idB)
  }

  // MARK: - Polling Lifecycle

  @Test("starts with empty state")
  func startsWithEmptyState() {
    let poller = makePoller()
    #expect(poller.servers.isEmpty)
    #expect(poller.connectionStatuses.isEmpty)
    #expect(poller.blockingStatuses.isEmpty)
    #expect(poller.querySummaries.isEmpty)
  }

  @Test("startPolling begins polling")
  func startPollingBeginsPolling() async {
    let id = UUID()
    serverOperator.servers = [ServerConfig(id: id, url: "http://a.local", version: .v6)]
    serverOperator.getBlockingStatusStub = [id: .success(.enabled)]
    let poller = makePoller()

    poller.startPolling()

    #expect(scheduler.startCount == 1)
    #expect(scheduler.lastInterval == 3600)

    await scheduler.fireTick()

    #expect(serverOperator.getBlockingStatusCallCount == 1)
    #expect(poller.connectionStatuses[id] == .connected)
    #expect(poller.blockingStatuses[id] == .enabled)
  }

  @Test("single failure flips the row immediately")
  func singleFailureFlipsImmediately() async {
    let id = UUID()
    serverOperator.servers = [ServerConfig(id: id, url: "http://a.local", version: .v6)]
    serverOperator.getBlockingStatusStub = [id: .success(.enabled)]
    let poller = makePoller()
    poller.startPolling()
    await scheduler.fireTick()
    #expect(poller.connectionStates[id] == .healthy)

    serverOperator.getBlockingStatusStub = [id: .failure(.network("blip"))]
    await scheduler.fireTick()
    guard case .unreachable? = poller.connectionStates[id] else {
      Issue.record("expected unreachable after the first failed check")
      return
    }
    #expect(poller.connectionStatuses[id] == .disconnected, "menu follows the row state")
  }

  @Test("failure flips to classified error on first failed check")
  func failureFlipsToClassifiedError() async {
    let id = UUID()
    serverOperator.servers = [ServerConfig(id: id, url: "http://a.local", version: .v6)]
    serverOperator.getBlockingStatusStub = [id: .success(.enabled)]
    let poller = makePoller()
    poller.startPolling()
    await scheduler.fireTick()

    serverOperator.getBlockingStatusStub = [id: .failure(.invalidCredentials)]
    await scheduler.fireTick()

    #expect(poller.connectionStates[id] == .authError(reason: .passwordMayHaveChanged))
    #expect(poller.connectionStatuses[id] == .disconnected)
    #expect(poller.blockingStatuses[id] == nil)
  }

  @Test("a rejected certificate flips the row to certificateRejected")
  func certificateRejectionFlipsRow() async throws {
    let id = UUID()
    serverOperator.servers = [ServerConfig(id: id, url: "https://a.local", version: .v6)]
    serverOperator.getBlockingStatusStub = [id: .success(.enabled)]
    let poller = makePoller()
    poller.startPolling()
    let beforeSuccess = Date()
    await scheduler.fireTick()
    let afterSuccess = Date()

    serverOperator.getBlockingStatusStub = [id: .failure(.tlsUntrusted)]
    await scheduler.fireTick()

    guard case .certificateRejected(let lastSeen)? = poller.connectionStates[id] else {
      Issue.record("expected certificateRejected after a TLS failure")
      return
    }
    let seen = try #require(lastSeen)
    #expect(seen >= beforeSuccess && seen <= afterSuccess, "lastSeen is the last successful check time")
    #expect(poller.connectionStatuses[id] == .disconnected)
    #expect(poller.blockingStatuses[id] == nil)
  }

  @Test("a certificate rejection replaces an authError")
  func certificateRejectionReplacesAuthError() async {
    let id = UUID()
    serverOperator.servers = [ServerConfig(id: id, url: "https://a.local", version: .v6)]
    serverOperator.getBlockingStatusStub = [id: .success(.enabled)]
    let poller = makePoller()
    poller.startPolling()
    await scheduler.fireTick()

    serverOperator.getBlockingStatusStub = [id: .failure(.invalidCredentials)]
    await scheduler.fireTick()
    #expect(poller.connectionStates[id] == .authError(reason: .passwordMayHaveChanged))

    // TLS fails before authentication, so the rejection is the stronger signal.
    serverOperator.getBlockingStatusStub = [id: .failure(.tlsUntrusted)]
    await scheduler.fireTick()
    guard case .certificateRejected? = poller.connectionStates[id] else {
      Issue.record("expected certificateRejected to replace the authError")
      return
    }
  }

  @Test("unreachable classification carries lastSeen; instant recovery on success")
  func unreachableCarriesLastSeenAndRecoversInstantly() async {
    let id = UUID()
    serverOperator.servers = [ServerConfig(id: id, url: "http://a.local", version: .v6)]
    serverOperator.getBlockingStatusStub = [id: .success(.enabled)]
    let poller = makePoller()
    poller.startPolling()
    await scheduler.fireTick()

    serverOperator.getBlockingStatusStub = [id: .failure(.network("down"))]
    await scheduler.fireTick()
    await scheduler.fireTick()
    let lastSeen = poller.connectionStates[id]
    guard case .unreachable(let date)? = lastSeen else {
      Issue.record("expected unreachable, got \(String(describing: lastSeen))")
      return
    }
    #expect(date != nil)

    serverOperator.getBlockingStatusStub = [id: .success(.enabled)]
    await scheduler.fireTick()
    #expect(poller.connectionStates[id] == .healthy)
  }

  @Test("failed blocking toggle does not flip the row; the next poll does")
  func failedToggleLeavesRowUntilNextPoll() async {
    let id = UUID()
    serverOperator.servers = [ServerConfig(id: id, url: "http://a.local", version: .v6)]
    serverOperator.getBlockingStatusStub = [id: .success(.enabled)]
    let poller = makePoller()
    poller.startPolling()
    await scheduler.fireTick()

    // Toggle fails: menu flips red immediately; the row stays put — a failed
    // toggle carries no auth/unreachable classification.
    serverOperator.setBlockingStub = [id: false]
    let results = await poller.applyBlockingChange(enabled: false, duration: nil, scope: .all)
    #expect(results[id] == false)
    #expect(poller.connectionStatuses[id] == .disconnected)
    #expect(poller.connectionStates[id] == .healthy)

    // Next poll also fails → row flips with a proper classification.
    serverOperator.getBlockingStatusStub = [id: .failure(.network("down"))]
    await scheduler.fireTick()
    guard case .unreachable? = poller.connectionStates[id] else {
      Issue.record("expected unreachable after toggle failure + poll failure")
      return
    }
  }

  @Test("successful blocking toggle resets row to healthy")
  func successfulToggleResetsRow() async {
    let id = UUID()
    serverOperator.servers = [ServerConfig(id: id, url: "http://a.local", version: .v6)]
    serverOperator.getBlockingStatusStub = [id: .failure(.network("down"))]
    let poller = makePoller()
    poller.startPolling()
    await scheduler.fireTick()
    await scheduler.fireTick()
    guard case .unreachable? = poller.connectionStates[id] else {
      Issue.record("expected unreachable before toggle")
      return
    }

    serverOperator.setBlockingStub = [id: true]
    let results = await poller.applyBlockingChange(enabled: true, duration: nil, scope: .all)
    #expect(results[id] == true)
    #expect(poller.connectionStates[id] == .healthy)
    #expect(poller.connectionStatuses[id] == .connected)
  }

  @Test("no state entry before the first poll")
  func noEntryBeforeFirstPoll() {
    let id = UUID()
    serverOperator.servers = [ServerConfig(id: id, url: "http://a.local", version: .v6)]
    let poller = makePoller()
    #expect(poller.connectionStates[id] == nil)
  }

  @Test("unreachable state seeds lastSeen with the launch time")
  func unreachableSeedsLastSeenFromLaunch() async {
    let id = UUID()
    serverOperator.servers = [ServerConfig(id: id, url: "http://a.local", version: .v6)]
    serverOperator.getBlockingStatusStub = [id: .failure(.network("down"))]
    let poller = makePoller()
    poller.startPolling()
    await scheduler.fireTick()
    await scheduler.fireTick()
    guard case .unreachable(let lastSeen)? = poller.connectionStates[id] else {
      Issue.record("expected unreachable")
      return
    }
    #expect(lastSeen != nil, "launch-seeded lastSeen powers the 'last seen' counter")
  }

  @Test("authError is not downgraded by later unreachable failures")
  func authErrorNotDowngradedByUnreachable() async {
    let id = UUID()
    serverOperator.servers = [ServerConfig(id: id, url: "http://a.local", version: .v6)]
    serverOperator.getBlockingStatusStub = [id: .success(.enabled)]
    let poller = makePoller()
    poller.startPolling()
    await scheduler.fireTick()

    // Enter authError via two auth failures.
    serverOperator.getBlockingStatusStub = [id: .failure(.invalidCredentials)]
    await scheduler.fireTick()
    await scheduler.fireTick()
    #expect(poller.connectionStates[id] == .authError(reason: .passwordMayHaveChanged))

    // Two transient network failures must NOT flip the row to unreachable.
    serverOperator.getBlockingStatusStub = [id: .failure(.network("blip"))]
    await scheduler.fireTick()
    await scheduler.fireTick()
    #expect(poller.connectionStates[id] == .authError(reason: .passwordMayHaveChanged))
    #expect(poller.connectionStatuses[id] == .disconnected)
  }

  @Test("certificateRejected is not downgraded by later unreachable failures")
  func certificateRejectionNotDowngradedByUnreachable() async {
    let id = UUID()
    serverOperator.servers = [ServerConfig(id: id, url: "https://a.local", version: .v6)]
    serverOperator.getBlockingStatusStub = [id: .success(.enabled)]
    let poller = makePoller()
    poller.startPolling()
    await scheduler.fireTick()

    serverOperator.getBlockingStatusStub = [id: .failure(.tlsUntrusted)]
    await scheduler.fireTick()
    guard case .certificateRejected? = poller.connectionStates[id] else {
      Issue.record("expected certificateRejected first")
      return
    }

    // A plain network failure must NOT flip the row; the trust affordance stays.
    serverOperator.getBlockingStatusStub = [id: .failure(.network("blip"))]
    await scheduler.fireTick()
    await scheduler.fireTick()
    guard case .certificateRejected? = poller.connectionStates[id] else {
      Issue.record("a network blip must not downgrade certificateRejected")
      return
    }
    #expect(poller.connectionStatuses[id] == .disconnected)

    // A success is authoritative and resets the row.
    serverOperator.getBlockingStatusStub = [id: .success(.enabled)]
    await scheduler.fireTick()
    #expect(poller.connectionStates[id] == .healthy)
  }

  @Test("unreachable upgrades to authError once authentication fails")
  func unreachableUpgradesToAuthError() async {
    let id = UUID()
    serverOperator.servers = [ServerConfig(id: id, url: "http://a.local", version: .v6)]
    serverOperator.getBlockingStatusStub = [id: .failure(.network("down"))]
    let poller = makePoller()
    poller.startPolling()
    await scheduler.fireTick()
    await scheduler.fireTick()
    guard case .unreachable? = poller.connectionStates[id] else {
      Issue.record("expected unreachable first")
      return
    }

    serverOperator.getBlockingStatusStub = [id: .failure(.invalidCredentials)]
    await scheduler.fireTick()
    await scheduler.fireTick()
    #expect(poller.connectionStates[id] == .authError(reason: .passwordMayHaveChanged))
  }

  // MARK: - refreshServer (manual retry)

  @Test("refreshServer success is authoritative and resets the row")
  func refreshServerSuccessIsAuthoritative() async {
    let id = UUID()
    serverOperator.servers = [ServerConfig(id: id, url: "http://a.local", version: .v6)]
    serverOperator.getBlockingStatusStub = [id: .failure(.network("down"))]
    let poller = makePoller()
    poller.startPolling()
    await scheduler.fireTick()
    await scheduler.fireTick()
    guard case .unreachable? = poller.connectionStates[id] else {
      Issue.record("expected unreachable before retry")
      return
    }

    serverOperator.checkServerStub = [id: .success(.enabled)]
    let result = await poller.refreshServer(id: id)
    #expect(result == .healthy)
    #expect(poller.connectionStates[id] == .healthy)
    #expect(poller.connectionStatuses[id] == .connected)
    #expect(poller.blockingStatuses[id] == .enabled)
    #expect(serverOperator.checkServerCallCount == 1)

    // A single poll failure after a successful retry flips the row again
    // (first-failure onset) — recovery is instant, onset is immediate.
    serverOperator.getBlockingStatusStub = [id: .failure(.network("blip"))]
    await scheduler.fireTick()
    guard case .unreachable? = poller.connectionStates[id] else {
      Issue.record("expected unreachable after poll failure")
      return
    }
  }

  @Test("refreshServer failure flips the row immediately with classification")
  func refreshServerFailureFlipsImmediately() async {
    let id = UUID()
    serverOperator.servers = [ServerConfig(id: id, url: "http://a.local", version: .v6)]
    serverOperator.getBlockingStatusStub = [id: .success(.enabled)]
    let poller = makePoller()
    poller.startPolling()
    await scheduler.fireTick()

    serverOperator.checkServerStub = [id: .failure(.invalidCredentials)]
    let result = await poller.refreshServer(id: id)
    #expect(result == .authError(reason: .passwordMayHaveChanged))
    #expect(poller.connectionStates[id] == .authError(reason: .passwordMayHaveChanged))
    #expect(poller.connectionStatuses[id] == .disconnected)
    #expect(poller.blockingStatuses[id] == nil)
  }

  @Test("refreshServer reports a rejected certificate")
  func refreshServerReportsCertificateRejection() async {
    let id = UUID()
    serverOperator.servers = [ServerConfig(id: id, url: "https://a.local", version: .v6)]
    serverOperator.getBlockingStatusStub = [id: .success(.enabled)]
    let poller = makePoller()
    poller.startPolling()
    await scheduler.fireTick()

    serverOperator.checkServerStub = [id: .failure(.tlsUntrusted)]
    let result = await poller.refreshServer(id: id)

    guard case .certificateRejected(let lastSeen) = result else {
      Issue.record("expected certificateRejected, got \(result)")
      return
    }
    #expect(lastSeen != nil)
    #expect(poller.connectionStates[id] == result)
    #expect(poller.connectionStatuses[id] == .disconnected)
    #expect(poller.blockingStatuses[id] == nil)
  }

  @Test("refreshServer keeps a stronger diagnosis on a network failure")
  func refreshServerKeepsStrongerDiagnosisOnNetworkFailure() async {
    let id = UUID()
    serverOperator.servers = [ServerConfig(id: id, url: "https://a.local", version: .v6)]
    serverOperator.getBlockingStatusStub = [id: .failure(.tlsUntrusted)]
    let poller = makePoller()
    poller.startPolling()
    await scheduler.fireTick()
    guard case .certificateRejected? = poller.connectionStates[id] else {
      Issue.record("expected certificateRejected before the refresh")
      return
    }

    serverOperator.checkServerStub = [id: .failure(.network("blip"))]
    var result = await poller.refreshServer(id: id)
    guard case .certificateRejected = result else {
      Issue.record("a network failure must not downgrade certificateRejected, got \(result)")
      return
    }
    #expect(poller.connectionStates[id] == result)
    #expect(poller.connectionStatuses[id] == .disconnected)

    // An authError is equally stronger than a plain connectivity failure.
    serverOperator.getBlockingStatusStub = [id: .failure(.invalidCredentials)]
    await scheduler.fireTick()
    #expect(poller.connectionStates[id] == .authError(reason: .passwordMayHaveChanged))

    result = await poller.refreshServer(id: id)
    #expect(result == .authError(reason: .passwordMayHaveChanged))
    #expect(poller.connectionStates[id] == .authError(reason: .passwordMayHaveChanged))

    // A success stays authoritative and resets the row.
    serverOperator.checkServerStub = [id: .success(.enabled)]
    result = await poller.refreshServer(id: id)
    #expect(result == .healthy)
    #expect(poller.connectionStates[id] == .healthy)
    #expect(poller.connectionStatuses[id] == .connected)
  }

  @Test("refreshServer is visible in checkingServerIDs while in flight")
  func refreshServerShowsInCheckingServerIDs() async {
    let id = UUID()
    serverOperator.servers = [ServerConfig(id: id, url: "http://a.local", version: .v6)]
    serverOperator.checkServerStub = [id: .success(.enabled)]
    let poller = makePoller()

    // One-shot gate: while the check is awaited, the id must be visible.
    serverOperator.checkServerGate = { [poller] in
      #expect(poller.checkingServerIDs.contains(id))
    }
    _ = await poller.refreshServer(id: id)
    #expect(poller.checkingServerIDs.isEmpty, "cleared after completion")
  }

  @Test("refreshServer double-run is a no-op")
  func refreshServerDoubleRunIsNoOp() async {
    let id = UUID()
    serverOperator.servers = [ServerConfig(id: id, url: "http://a.local", version: .v6)]
    serverOperator.checkServerStub = [id: .success(.enabled)]
    let poller = makePoller()

    var release: CheckedContinuation<Void, Never>?
    serverOperator.checkServerGate = {
      await withCheckedContinuation { release = $0 }
    }

    async let first: ServerConnectionState = poller.refreshServer(id: id)
    await waitUntil { poller.checkingServerIDs.contains(id) }
    // Second call while in flight must not start a second check.
    _ = await poller.refreshServer(id: id)
    #expect(serverOperator.checkServerCallCount == 1)
    release?.resume()
    let firstResult = await first
    #expect(firstResult == .healthy)
  }

  @Test("refreshServer discards a result for a connection that changed in flight")
  func refreshServerDiscardsResultAfterConnectionChange() async {
    let id = UUID()
    serverOperator.servers = [ServerConfig(id: id, url: "https://a.local", version: .v6)]
    let poller = makePoller()

    var resumeCheck: (() -> Void)?
    serverOperator.checkServerGate = {
      await withCheckedContinuation { continuation in
        resumeCheck = { continuation.resume() }
      }
    }
    serverOperator.checkServerStub = [id: .failure(.tlsUntrusted)]
    let refreshTask = Task { await poller.refreshServer(id: id) }
    await waitUntil { serverOperator.checkServerCallCount == 1 }

    // Hold the sink-triggered poll so only the manual check's result can land.
    var resumePoll: (() -> Void)?
    serverOperator.getBlockingStatusGate = {
      await withCheckedContinuation { continuation in
        resumePoll = { continuation.resume() }
      }
    }
    serverOperator.getBlockingStatusStub = [id: .failure(.network("blip"))]
    serverOperator.servers = [ServerConfig(id: id, url: "https://b.local", version: .v6)]
    await waitUntil {
      poller.servers.first?.url == "https://b.local" && serverOperator.getBlockingStatusCallCount == 1
    }
    resumeCheck?()

    let result = await refreshTask.value
    guard case .unreachable = result else {
      Issue.record("a stale TLS failure must not describe the new connection, got \(result)")
      return
    }
    #expect(poller.connectionStates[id] == nil)
    #expect(poller.connectionStatuses[id] == nil)
    #expect(poller.blockingStatuses[id] == nil)

    // The new connection's own check is applied normally.
    resumePoll?()
    await waitUntil { poller.connectionStates[id] != nil }
    guard case .unreachable? = poller.connectionStates[id] else {
      Issue.record("the follow-up poll must describe the new connection")
      return
    }
  }

  @Test("refreshServer discards a result that overlapped a manual toggle")
  func refreshServerDiscardsResultAfterManualToggle() async {
    let id = UUID()
    serverOperator.servers = [ServerConfig(id: id, url: "http://a.local", version: .v6)]
    serverOperator.setBlockingStub = [id: true]
    serverOperator.getBlockingStatusStub = [id: .success(.disabled(.remaining(300)))]
    let poller = makePoller()
    var fired = false
    poller.onBlockingRestoredAutomatically = { _ in fired = true }
    poller.startPolling()
    await scheduler.fireTick()
    #expect(poller.blockingStatuses[id] == .disabled(.remaining(300)))

    var resumeCheck: (() -> Void)?
    serverOperator.checkServerGate = {
      await withCheckedContinuation { continuation in
        resumeCheck = { continuation.resume() }
      }
    }
    serverOperator.checkServerStub = [id: .success(.disabled(.remaining(300)))]
    let refreshTask = Task { await poller.refreshServer(id: id) }
    await waitUntil { serverOperator.checkServerCallCount == 1 }

    await poller.applyBlockingChange(enabled: true, duration: nil, scope: .all)
    resumeCheck?()
    let result = await refreshTask.value

    #expect(result == .healthy)
    #expect(poller.blockingStatuses[id] == .enabled)
    #expect(poller.connectionStates[id] == .healthy)

    serverOperator.getBlockingStatusStub = [id: .success(.enabled)]
    await scheduler.fireTick()
    #expect(fired == false, "a manual re-enable must not be reported as automatic")
  }

  @Test("startPolling while running is a no-op")
  func startPollingIsIdempotent() async {
    let id = UUID()
    serverOperator.servers = [ServerConfig(id: id, url: "http://a.local", version: .v6)]
    serverOperator.getBlockingStatusStub = [id: .success(.enabled)]
    let poller = makePoller()

    poller.startPolling()
    poller.startPolling()
    #expect(scheduler.startCount == 1)
    #expect(scheduler.isRunning)
  }

  @Test("empty servers clears state on poll")
  func emptyServersClearsStateOnPoll() async {
    let id = UUID()
    serverOperator.servers = [ServerConfig(id: id, url: "http://a.local", version: .v6)]
    mockNetwork.stubbedIP = "192.168.1.67"
    serverOperator.getBlockingStatusStub = [id: .success(.enabled)]
    serverOperator.getQuerySummaryStub = [id: .success(QuerySummary(totalQueries: 10, totalBlocked: 2))]
    serverOperator.getRecentBlockedStub = [
      id: .success([BlockedDomain(domain: "ads.com", timestamp: Date(), fromClientIp: "1.1.1.1")])
    ]
    let poller = makePoller()
    poller.startPolling()

    await scheduler.fireTick()
    #expect(poller.connectionStatuses.isEmpty == false)
    #expect(poller.recentBlocked.count == 1)

    // Removing all servers and polling again clears every published collection.
    serverOperator.servers = []

    // Let the sink process the removal first: it prunes removed IDs and spawns its
    // own poll. A manual tick fired before that would race the pending pruning and
    // could re-populate state from the previous stubs.
    await waitUntil { poller.servers.isEmpty }
    await scheduler.fireTick()

    #expect(poller.servers.isEmpty)
    #expect(poller.connectionStatuses.isEmpty)
    #expect(poller.blockingStatuses.isEmpty)
    #expect(poller.querySummaries.isEmpty)
    #expect(poller.recentBlocked.isEmpty)
  }

  @Test("pollNow restarts polling and polls immediately")
  func pollNowRestartsPolling() async {
    let id = UUID()
    serverOperator.servers = [ServerConfig(id: id, url: "http://a.local", version: .v6)]
    serverOperator.getBlockingStatusStub = [id: .success(.enabled)]
    let poller = makePoller()

    poller.startPolling()
    await scheduler.fireTick()
    #expect(serverOperator.getBlockingStatusCallCount == 1)

    poller.pollNow()

    #expect(scheduler.startCount == 2)

    await scheduler.fireTick()
    #expect(serverOperator.getBlockingStatusCallCount == 2)
  }

  // MARK: - Polls In Flight

  @Test("pollNow during a poll queues a repoll instead of restarting")
  func pollNowDuringPollQueuesRepoll() async {
    let id = UUID()
    serverOperator.servers = [ServerConfig(id: id, url: "http://a.local", version: .v6)]
    serverOperator.getBlockingStatusStub = [id: .success(.enabled)]
    let gate = CallGate()
    serverOperator.getBlockingStatusGate = { await gate.wait() }
    let poller = makePoller()
    poller.startPolling()
    #expect(scheduler.startCount == 1)

    let tickTask = Task { await scheduler.fireTick() }
    await waitUntil { gate.waitingCount == 1 }

    poller.pollNow()
    #expect(scheduler.startCount == 1, "pollNow must not restart the running scheduler")

    gate.releaseAll()
    await tickTask.value

    #expect(serverOperator.getBlockingStatusCallCount == 2, "the queued poll runs after the in-flight one")
    #expect(poller.connectionStates[id] == .healthy)
  }

  @Test("a cancelled poll does not flip rows")
  func cancelledPollDoesNotFlipRows() async {
    let id = UUID()
    serverOperator.servers = [ServerConfig(id: id, url: "http://a.local", version: .v6)]
    serverOperator.getBlockingStatusStub = [id: .success(.enabled)]
    let poller = makePoller()
    poller.startPolling()
    await scheduler.fireTick()
    #expect(poller.connectionStates[id] == .healthy)

    // The next fetch reports the cancellation as a network failure, exactly like
    // a cancelled request does.
    let gate = CallGate()
    serverOperator.getBlockingStatusGate = {
      try? await gate.waitCancellable()
    }
    serverOperator.getBlockingStatusStub = [id: .failure(.network("cancelled"))]
    let pollTask = Task { await scheduler.fireTick() }
    await waitUntil { gate.waitingCount == 1 }

    pollTask.cancel()
    await pollTask.value

    #expect(poller.connectionStates[id] == .healthy)
    #expect(poller.blockingStatuses[id] == .enabled)
  }

  @Test("a poll that exceeds the deadline ends and writes nothing")
  func pollDeadlineEndsPollWithoutWriting() async {
    let id = UUID()
    serverOperator.servers = [ServerConfig(id: id, url: "http://a.local", version: .v6)]
    serverOperator.getBlockingStatusStub = [id: .success(.enabled)]
    let deadlineGate = CallGate()
    let poller = makePoller(pollDeadlineSleep: { _ in
      _ = try? await deadlineGate.waitCancellable()
    })
    poller.startPolling()
    await scheduler.fireTick()
    #expect(poller.connectionStates[id] == .healthy)

    let statusGate = CallGate()
    serverOperator.getBlockingStatusGate = {
      try? await statusGate.waitCancellable()
    }
    serverOperator.getBlockingStatusStub = [id: .failure(.network("cancelled"))]
    let pollTask = Task { await scheduler.fireTick() }
    await waitUntil { deadlineGate.waitingCount == 1 && statusGate.waitingCount == 1 }

    deadlineGate.releaseAll()
    await pollTask.value

    #expect(poller.connectionStates[id] == .healthy)
    #expect(poller.blockingStatuses[id] == .enabled)

    // The poll slot is free again: the next tick runs a whole new poll.
    serverOperator.getBlockingStatusStub = [id: .failure(.network("down"))]
    await scheduler.fireTick()
    #expect(serverOperator.getBlockingStatusCallCount == 3)
    guard case .unreachable? = poller.connectionStates[id] else {
      Issue.record("the poll after the deadline must be a full poll")
      return
    }
  }

  @Test("a stalled unblock re-check ends at the deadline")
  func stalledUnblockRecheckEndsAtDeadline() async {
    let id = UUID()
    serverOperator.servers = [ServerConfig(id: id, url: "http://a.local", version: .v6)]
    serverOperator.setBlockingStub = [id: true]
    serverOperator.getBlockingStatusStub = [id: .success(.disabled(.remaining(300)))]
    let deadlineGate = CallGate()
    let timer = TimerManager()
    let poller = makePollerWithTimer(
      timer,
      sleep: { _ in },
      pollDeadlineSleep: { _ in
        _ = try? await deadlineGate.waitCancellable()
      }
    )
    await poller.applyBlockingChange(enabled: false, duration: 0, scope: .all)

    // The countdown end starts the re-check; its first status read stalls.
    let statusGate = CallGate()
    serverOperator.getBlockingStatusGate = {
      try? await statusGate.waitCancellable()
    }
    serverOperator.getBlockingStatusStub = [id: .failure(.network("cancelled"))]
    timer.countdownTick()
    await waitUntil { deadlineGate.waitingCount == 1 && statusGate.waitingCount == 1 }

    deadlineGate.releaseAll()
    await settle()

    // The stalled read wrote nothing, and the re-check stopped before the summary fetch.
    #expect(poller.connectionStates[id] == .healthy)
    #expect(poller.blockingStatuses[id] == .disabled(.remaining(0)))
    #expect(serverOperator.getQuerySummaryCallCount == 0)

    // The poll slot is free again: a menu refresh runs a whole new poll.
    serverOperator.getBlockingStatusStub = [id: .success(.enabled)]
    poller.pollNow()
    #expect(scheduler.startCount == 1, "the stalled re-check no longer owns the poll slot")
    await scheduler.fireTick()

    #expect(serverOperator.getBlockingStatusCallCount == 2, "the re-check then a fresh poll")
    #expect(serverOperator.getQuerySummaryCallCount == 1)
    #expect(poller.blockingStatuses[id] == .enabled)
  }

  @Test("pollNow during the unblock re-check repolls afterwards")
  func pollNowDuringUnblockRecheckRepollsAfterwards() async {
    let id = UUID()
    serverOperator.servers = [ServerConfig(id: id, url: "http://a.local", version: .v6)]
    serverOperator.setBlockingStub = [id: true]
    serverOperator.getBlockingStatusStub = [id: .success(.enabled)]
    let timer = TimerManager()
    let poller = makePollerWithTimer(timer) { _ in }
    await poller.applyBlockingChange(enabled: false, duration: 0, scope: .all)

    let gate = CallGate()
    serverOperator.getBlockingStatusGate = { await gate.wait() }
    timer.countdownTick()
    await waitUntil { gate.waitingCount == 1 }

    poller.pollNow()
    #expect(scheduler.startCount == 0, "the re-check owns the poll slot")

    gate.releaseAll()
    await waitUntil { serverOperator.getBlockingStatusCallCount == 2 }
    await waitUntil { serverOperator.getQuerySummaryCallCount == 1 }

    #expect(serverOperator.getBlockingStatusCallCount == 2, "the re-check then one queued poll")
    #expect(serverOperator.getQuerySummaryCallCount == 1, "the queued poll is a full poll")
    #expect(poller.connectionStates[id] == .healthy)
  }

  // MARK: - Status Aggregation

  @Test("getBlockingStatus populates blocking statuses per server")
  func getBlockingStatusPopulatesBlockingStatuses() async {
    let idA = UUID()
    let idB = UUID()
    serverOperator.servers = [
      ServerConfig(id: idA, url: "http://a.local", version: .v6),
      ServerConfig(id: idB, url: "http://b.local", version: .v6)
    ]
    serverOperator.getBlockingStatusStub = [idA: .success(.enabled), idB: .success(.disabled(.remaining(120)))]
    let poller = makePoller()
    poller.startPolling()

    await scheduler.fireTick()

    #expect(poller.blockingStatuses[idA] == .enabled)
    #expect(poller.blockingStatuses[idB] == .disabled(.remaining(120)))
    #expect(poller.connectionStatuses[idA] == .connected)
    #expect(poller.connectionStatuses[idB] == .connected)
  }

  @Test("failed check marks server disconnected on the first failure")
  func failedCheckMarksDisconnected() async {
    let id = UUID()
    serverOperator.servers = [ServerConfig(id: id, url: "http://a.local", version: .v6)]
    serverOperator.getBlockingStatusStub = [id: .failure(.network("test"))]
    let poller = makePoller()
    poller.startPolling()

    await scheduler.fireTick()

    #expect(poller.connectionStatuses[id] == .disconnected)
    #expect(poller.blockingStatuses[id] == nil)
  }

  @Test("getQuerySummary populates query summaries")
  func getQuerySummaryPopulatesQuerySummaries() async {
    let id = UUID()
    serverOperator.servers = [ServerConfig(id: id, url: "http://a.local", version: .v6)]
    serverOperator.getQuerySummaryStub = [id: .success(QuerySummary(totalQueries: 100, totalBlocked: 5))]
    let poller = makePoller()
    poller.startPolling()

    await scheduler.fireTick()

    #expect(poller.querySummaries[id]?.totalQueries == 100)
    #expect(poller.querySummaries[id]?.totalBlocked == 5)
  }

  @Test("nil query summary removes entry")
  func nilQuerySummaryRemovesEntry() async {
    let id = UUID()
    serverOperator.servers = [ServerConfig(id: id, url: "http://a.local", version: .v6)]
    serverOperator.getQuerySummaryStub = [id: .failure(.network("offline"))]
    let poller = makePoller()
    poller.startPolling()

    await scheduler.fireTick()

    #expect(poller.querySummaries[id] == nil)
  }

  // MARK: - applyBlockingChange()

  @Test("applyBlockingChange success reflects state immediately")
  func applyBlockingChangeSuccessReflectsState() async {
    let id = UUID()
    serverOperator.servers = [ServerConfig(id: id, url: "http://a.local", version: .v6)]
    serverOperator.setBlockingStub = [id: true]
    let poller = makePoller()

    await poller.applyBlockingChange(enabled: true, duration: nil, scope: .all)

    #expect(serverOperator.setBlockingCallCount == 1)
    #expect(serverOperator.setBlockingLastEnabled == true)
    #expect(serverOperator.setBlockingLastDuration == nil)
    #expect(poller.blockingStatuses[id] == .enabled)
    #expect(poller.connectionStatuses[id] == .connected)
  }

  @Test("applyBlockingChange success with duration produces disabled with remaining time")
  func applyBlockingChangeSuccessWithDuration() async {
    let id = UUID()
    serverOperator.servers = [ServerConfig(id: id, url: "http://a.local", version: .v6)]
    serverOperator.setBlockingStub = [id: true]
    let poller = makePoller()

    await poller.applyBlockingChange(enabled: false, duration: 300, scope: .all)

    #expect(poller.blockingStatuses[id] == .disabled(.remaining(300)))
    #expect(poller.connectionStatuses[id] == .connected)
  }

  @Test("applyBlockingChange failure marks disconnected")
  func applyBlockingChangeFailureMarksDisconnected() async {
    let id = UUID()
    serverOperator.servers = [ServerConfig(id: id, url: "http://a.local", version: .v6)]
    serverOperator.setBlockingStub = [id: false]
    let poller = makePoller()

    await poller.applyBlockingChange(enabled: true, duration: nil, scope: .all)

    #expect(poller.connectionStatuses[id] == .disconnected)
    #expect(poller.blockingStatuses[id] == nil)
  }

  @Test("applyBlockingChange owns the countdown pill")
  func applyBlockingChangeOwnsCountdownPill() async {
    let id = UUID()
    serverOperator.servers = [ServerConfig(id: id, url: "http://a.local", version: .v6)]
    serverOperator.setBlockingStub = [id: true]

    let timer = TimerManager()
    let poller = makePollerWithTimer(timer)

    // Time-boxed disable starts the countdown pill...
    await poller.applyBlockingChange(enabled: false, duration: 300, scope: .all)
    #expect(timer.isRunning == true)
    #expect(timer.totalDuration == 300)

    // ...re-enable cancels it.
    await poller.applyBlockingChange(enabled: true, duration: nil, scope: .all)
    #expect(timer.isRunning == false)
  }

  // MARK: - One-Server Blocking Changes

  @Test("A one-server change passes its scope")
  func oneServerChangePassesScope() async {
    let (idA, idB) = configureTwoV6Servers()
    serverOperator.setBlockingStub = [idA: true]
    serverOperator.getBlockingStatusStub = [
      idA: .success(.disabled(.remaining(300))),
      idB: .success(.enabled)
    ]
    let timer = TimerManager()
    let poller = makePollerWithTimer(timer)

    await poller.applyBlockingChange(enabled: false, duration: 300, scope: .server(idA))

    #expect(serverOperator.setBlockingLastScope == .server(idA))
  }

  @Test("Resuming one server keeps the other server's countdown")
  func resumingOneServerKeepsOtherCountdown() async {
    let (idA, idB) = configureTwoV6Servers()
    serverOperator.setBlockingStub = [idA: true, idB: true]
    let timer = TimerManager()
    let poller = makePollerWithTimer(timer)
    await poller.applyBlockingChange(enabled: false, duration: 1200, scope: .all)

    serverOperator.setBlockingStub = [idA: true]
    serverOperator.getBlockingStatusStub = [
      idA: .success(.enabled),
      idB: .success(.disabled(.remaining(1100)))
    ]
    await poller.applyBlockingChange(enabled: true, duration: nil, scope: .server(idA))

    #expect(timer.isRunning)
    #expect(timer.totalDuration == 1100)
  }

  @Test("Resuming one server keeps the other server's pause with no end time")
  func resumingOneServerKeepsOtherIndefinitePause() async {
    let (idA, idB) = configureTwoV6Servers()
    serverOperator.setBlockingStub = [idA: true, idB: true]
    let timer = TimerManager()
    let poller = makePollerWithTimer(timer)
    await poller.applyBlockingChange(enabled: false, duration: 1200, scope: .all)

    serverOperator.setBlockingStub = [idA: true]
    serverOperator.getBlockingStatusStub = [
      idA: .success(.enabled),
      idB: .success(.disabled(.indefinite))
    ]
    await poller.applyBlockingChange(enabled: true, duration: nil, scope: .server(idA))

    #expect(timer.isRunning)
    #expect(timer.totalDuration == nil)
  }

  @Test("A shorter pause on one server does not shorten the countdown")
  func shorterOneServerPauseKeepsLongerCountdown() async {
    let (idA, idB) = configureTwoV6Servers()
    serverOperator.setBlockingStub = [idA: true, idB: true]
    let timer = TimerManager()
    let poller = makePollerWithTimer(timer)
    await poller.applyBlockingChange(enabled: false, duration: 1200, scope: .all)

    serverOperator.setBlockingStub = [idB: true]
    serverOperator.getBlockingStatusStub = [
      idA: .success(.disabled(.remaining(1200))),
      idB: .success(.disabled(.remaining(300)))
    ]
    await poller.applyBlockingChange(enabled: false, duration: 300, scope: .server(idB))

    #expect(timer.totalDuration == 1200)
  }

  @Test("Resuming the last paused server stops the countdown")
  func resumingLastPausedServerStopsCountdown() async {
    let (idA, idB) = configureTwoV6Servers()
    serverOperator.setBlockingStub = [idA: true]
    serverOperator.getBlockingStatusStub = [
      idA: .success(.disabled(.remaining(300))),
      idB: .success(.enabled)
    ]
    let timer = TimerManager()
    let poller = makePollerWithTimer(timer)
    await poller.applyBlockingChange(enabled: false, duration: 300, scope: .server(idA))
    #expect(timer.isRunning)

    serverOperator.getBlockingStatusStub = [
      idA: .success(.enabled),
      idB: .success(.enabled)
    ]
    await poller.applyBlockingChange(enabled: true, duration: nil, scope: .server(idA))

    #expect(timer.isRunning == false)
  }

  @Test("A failed state read does not hide a successful change")
  func failedStateReadDoesNotHideSuccessfulChange() async {
    let (idA, idB) = configureTwoV6Servers()
    serverOperator.setBlockingStub = [idA: true]
    serverOperator.getBlockingStatusStub = [
      idA: .success(.disabled(.remaining(300))),
      idB: .failure(.network("down"))
    ]
    let timer = TimerManager()
    let poller = makePollerWithTimer(timer)

    let results = await poller.applyBlockingChange(enabled: false, duration: 300, scope: .server(idA))

    #expect(results == [idA: true])
    #expect(timer.totalDuration == 300)
  }

  @Test("A failed state read keeps the other server's countdown")
  func failedStateReadKeepsOtherCountdown() async {
    let (idA, idB) = configureTwoV6Servers()
    serverOperator.setBlockingStub = [idA: true, idB: true]
    let timer = TimerManager()
    let poller = makePollerWithTimer(timer)
    await poller.applyBlockingChange(enabled: false, duration: 1200, scope: .all)

    serverOperator.setBlockingStub = [idA: true]
    serverOperator.getBlockingStatusStub = [
      idA: .success(.enabled),
      idB: .failure(.network("down"))
    ]
    await poller.applyBlockingChange(enabled: true, duration: nil, scope: .server(idA))

    #expect(timer.isRunning)
    #expect(timer.totalDuration == 1200)
  }

  @Test("A failed state read keeps the other server's pause with no end time")
  func failedStateReadKeepsOtherIndefinitePause() async {
    let (idA, idB) = configureTwoV6Servers()
    serverOperator.setBlockingStub = [idA: true, idB: true]
    let timer = TimerManager()
    let poller = makePollerWithTimer(timer)
    await poller.applyBlockingChange(enabled: false, duration: nil, scope: .all)

    serverOperator.setBlockingStub = [idA: true]
    serverOperator.getBlockingStatusStub = [
      idA: .success(.enabled),
      idB: .failure(.network("down"))
    ]
    await poller.applyBlockingChange(enabled: true, duration: nil, scope: .server(idA))

    #expect(timer.isRunning)
    #expect(timer.totalDuration == nil)
  }

  @Test("A pause on a server that hides its timer shows the requested duration")
  func pauseOnServerWithHiddenTimerShowsRequestedDuration() async {
    let (idA, idB) = configureTwoV6Servers()
    serverOperator.setBlockingStub = [idA: true]
    serverOperator.getBlockingStatusStub = [
      idA: .success(.disabled(.unknown)),
      idB: .success(.enabled)
    ]
    let timer = TimerManager()
    let poller = makePollerWithTimer(timer)

    await poller.applyBlockingChange(enabled: false, duration: 300, scope: .server(idA))

    #expect(timer.totalDuration == 300)
  }

  @Test("A shorter pause on a server that hides its timer does not shorten the countdown")
  func shorterPauseOnServerWithHiddenTimerKeepsLongerCountdown() async {
    let (idA, idB) = configureTwoV6Servers()
    serverOperator.setBlockingStub = [idA: true, idB: true]
    let timer = TimerManager()
    let poller = makePollerWithTimer(timer)
    await poller.applyBlockingChange(enabled: false, duration: 1200, scope: .all)

    serverOperator.setBlockingStub = [idB: true]
    serverOperator.getBlockingStatusStub = [
      idA: .success(.disabled(.unknown)),
      idB: .success(.disabled(.unknown))
    ]
    await poller.applyBlockingChange(enabled: false, duration: 300, scope: .server(idB))

    #expect(timer.totalDuration == 1200)
  }

  @Test("A change on an unknown server sends no request and leaves no state")
  func changeOnUnknownServerSendsNoRequest() async {
    _ = configureTwoV6Servers()
    let unknown = UUID()
    let timer = TimerManager()
    let poller = makePollerWithTimer(timer)

    let results = await poller.applyBlockingChange(enabled: false, duration: 300, scope: .server(unknown))

    #expect(results == [unknown: false])
    #expect(serverOperator.setBlockingCallCount == 0)
    #expect(poller.connectionStatuses[unknown] == nil)
  }

  @Test("A later change on all servers owns the countdown")
  func laterAllServersChangeOwnsCountdown() async {
    let (idA, idB) = configureTwoV6Servers()
    serverOperator.setBlockingStub = [idA: true, idB: true]
    serverOperator.getBlockingStatusStub = [
      idA: .success(.disabled(.remaining(300))),
      idB: .success(.enabled)
    ]
    let timer = TimerManager()
    let poller = makePollerWithTimer(timer)
    serverOperator.getBlockingStatusGate = {
      await poller.applyBlockingChange(enabled: true, duration: nil, scope: .all)
    }

    await poller.applyBlockingChange(enabled: false, duration: 300, scope: .server(idA))

    #expect(timer.isRunning == false)
  }

  @Test("A stale read does not undo a confirmed pause")
  func staleReadDoesNotUndoConfirmedPause() async {
    let (idA, idB) = configureTwoV6Servers()
    serverOperator.setBlockingStub = [idA: true]
    serverOperator.getBlockingStatusStub = [
      idA: .success(.enabled),
      idB: .success(.enabled)
    ]
    let timer = TimerManager()
    let poller = makePollerWithTimer(timer)
    var firedIDs: Set<UUID>?
    poller.onBlockingRestoredAutomatically = { firedIDs = $0 }

    await poller.applyBlockingChange(enabled: false, duration: 300, scope: .server(idA))

    #expect(poller.blockingStatuses[idA] == .disabled(.remaining(300)))
    #expect(timer.isRunning)
    #expect(timer.totalDuration == 300)
    #expect(firedIDs == nil)
  }

  @Test("A one-server pause counts down during the status read")
  func oneServerPauseCountsDownDuringStatusRead() async {
    let (idA, idB) = configureTwoV6Servers()
    serverOperator.setBlockingStub = [idA: true]
    serverOperator.getBlockingStatusStub = [
      idA: .success(.enabled),
      idB: .success(.enabled)
    ]
    var now = ContinuousClock.now
    let timer = TimerManager()
    let poller = makePollerWithTimer(timer, now: { now })
    serverOperator.getBlockingStatusGate = {
      now += .seconds(20)
    }

    await poller.applyBlockingChange(enabled: false, duration: 300, scope: .server(idA))

    #expect(poller.blockingStatuses[idA] == .disabled(.remaining(280)))
    #expect(timer.totalDuration == 280)
  }

  @Test("A one-server pause that expires during the status read keeps the fresh state")
  func oneServerPauseExpiresDuringStatusRead() async {
    let (idA, idB) = configureTwoV6Servers()
    serverOperator.setBlockingStub = [idA: true]
    serverOperator.getBlockingStatusStub = [
      idA: .success(.enabled),
      idB: .success(.enabled)
    ]
    var now = ContinuousClock.now
    let timer = TimerManager()
    let poller = makePollerWithTimer(timer, now: { now })
    serverOperator.getBlockingStatusGate = {
      now += .seconds(15)
    }

    await poller.applyBlockingChange(enabled: false, duration: 10, scope: .server(idA))

    #expect(poller.blockingStatuses[idA] == .enabled)
    #expect(timer.isRunning == false)
  }

  @Test("A stale read does not undo a confirmed resume")
  func staleReadDoesNotUndoConfirmedResume() async {
    let (idA, idB) = configureTwoV6Servers()
    serverOperator.getBlockingStatusStub = [
      idA: .success(.disabled(.remaining(300))),
      idB: .success(.enabled)
    ]
    let timer = TimerManager()
    let poller = makePollerWithTimer(timer)
    var firedIDs: Set<UUID>?
    poller.onBlockingRestoredAutomatically = { firedIDs = $0 }
    poller.startPolling()
    await scheduler.fireTick()
    #expect(timer.isRunning)
    #expect(poller.blockingStatuses[idA] == .disabled(.remaining(300)))

    serverOperator.setBlockingStub = [idA: true]
    serverOperator.getBlockingStatusStub = [
      idA: .success(.disabled(.indefinite)),
      idB: .success(.enabled)
    ]
    await poller.applyBlockingChange(enabled: true, duration: nil, scope: .server(idA))

    #expect(poller.blockingStatuses[idA] == .enabled)
    #expect(timer.isRunning == false)
    #expect(firedIDs == nil)

    serverOperator.getBlockingStatusStub = [
      idA: .success(.enabled),
      idB: .success(.enabled)
    ]
    await scheduler.fireTick()

    #expect(firedIDs == nil)
  }

  @Test("Overlapping read and poll send one auto-reenable callback")
  func overlappingReadAndPollSendOneCallback() async {
    let (idA, idB) = configureTwoV6Servers()
    serverOperator.setBlockingStub = [idA: true, idB: true]
    serverOperator.getBlockingStatusStub = [
      idA: .success(.disabled(.remaining(300))),
      idB: .success(.disabled(.remaining(300)))
    ]
    let timer = TimerManager()
    let poller = makePollerWithTimer(timer)
    await poller.applyBlockingChange(enabled: false, duration: 300, scope: .all)
    #expect(poller.blockingStatuses[idA] == .disabled(.remaining(300)))
    #expect(poller.blockingStatuses[idB] == .disabled(.remaining(300)))

    var callbacks: [Set<UUID>] = []
    poller.onBlockingRestoredAutomatically = { callbacks.append($0) }
    serverOperator.getBlockingStatusStub = [
      idA: .success(.enabled),
      idB: .success(.enabled)
    ]
    let gate = CallGate()
    serverOperator.getBlockingStatusGate = { await gate.wait() }
    serverOperator.setBlockingStub = [idA: true]
    poller.startPolling()

    let change = Task {
      await poller.applyBlockingChange(enabled: true, duration: nil, scope: .server(idA))
    }
    await waitUntil { gate.waitingCount == 1 }
    let poll = Task { await scheduler.fireTick() }
    await poll.value
    gate.releaseAll()
    _ = await change.value

    #expect(callbacks == [[idB]])
  }

  @Test("A server deleted during the request leaves no status or timer")
  func deletedServerDuringRequestLeavesNoStatusOrTimer() async {
    let (idA, idB) = configureTwoV6Servers()
    serverOperator.setBlockingStub = [idA: true]
    serverOperator.getBlockingStatusStub = [idB: .success(.enabled)]
    let timer = TimerManager()
    let poller = makePollerWithTimer(timer)
    let gate = CallGate()
    serverOperator.setBlockingGate = { await gate.wait() }

    let change = Task {
      await poller.applyBlockingChange(enabled: false, duration: 300, scope: .server(idA))
    }
    await waitUntil { gate.waitingCount == 1 }
    serverOperator.servers = [ServerConfig(id: idB, url: "http://b.local", version: .v6)]
    await waitUntil { poller.servers.map(\.id) == [idB] }
    gate.releaseAll()
    _ = await change.value
    await settle()

    #expect(poller.blockingStatuses[idA] == nil)
    #expect(timer.isRunning == false)
  }

  @Test("A connection edit during a one-server pause discards the result")
  func connectionEditDuringOneServerPauseDiscardsResult() async {
    let (idA, idB) = configureTwoV6Servers()
    serverOperator.setBlockingStub = [idA: true]
    serverOperator.getBlockingStatusStub = [
      idA: .success(.enabled),
      idB: .success(.enabled)
    ]
    let timer = TimerManager()
    let poller = makePollerWithTimer(timer)
    let gate = CallGate()
    serverOperator.setBlockingGate = { await gate.wait() }

    let change = Task {
      await poller.applyBlockingChange(enabled: false, duration: 300, scope: .server(idA))
    }
    await waitUntil { gate.waitingCount == 1 }
    serverOperator.servers = [
      ServerConfig(id: idA, url: "http://a2.local", version: .v6),
      ServerConfig(id: idB, url: "http://b.local", version: .v6)
    ]
    await waitUntil { poller.servers.first { $0.id == idA }?.url == "http://a2.local" }
    await settle()
    gate.releaseAll()
    _ = await change.value
    await settle()

    #expect(poller.blockingStatuses[idA] == .enabled)
    #expect(timer.isRunning == false)
  }

  @Test("A connection edit during an all-servers pause discards the result")
  func connectionEditDuringAllServersPauseDiscardsResult() async {
    let (idA, idB) = configureTwoV6Servers()
    serverOperator.setBlockingStub = [idA: true]
    serverOperator.getBlockingStatusStub = [
      idA: .success(.enabled),
      idB: .success(.enabled)
    ]
    let timer = TimerManager()
    let poller = makePollerWithTimer(timer)
    let gate = CallGate()
    serverOperator.setBlockingGate = { await gate.wait() }

    let change = Task {
      await poller.applyBlockingChange(enabled: false, duration: 300, scope: .all)
    }
    await waitUntil { gate.waitingCount == 1 }
    serverOperator.servers = [
      ServerConfig(id: idA, url: "http://a2.local", version: .v6),
      ServerConfig(id: idB, url: "http://b.local", version: .v6)
    ]
    await waitUntil { poller.servers.first { $0.id == idA }?.url == "http://a2.local" }
    await settle()
    gate.releaseAll()
    _ = await change.value
    await settle()

    if case .some(.disabled) = poller.blockingStatuses[idA] {
      Issue.record("expected A not to be disabled")
    }
    #expect(timer.isRunning == false)
  }

  @Test("An indefinite pause whose read hides the timer runs with no end time")
  func indefinitePauseWithHiddenTimerRunsIndefinitely() async {
    let (idA, idB) = configureTwoV6Servers()
    serverOperator.setBlockingStub = [idA: true]
    serverOperator.getBlockingStatusStub = [
      idA: .success(.disabled(.unknown)),
      idB: .success(.enabled)
    ]
    let timer = TimerManager()
    let poller = makePollerWithTimer(timer)

    await poller.applyBlockingChange(enabled: false, duration: nil, scope: .server(idA))
    #expect(timer.isRunning)
    #expect(timer.totalDuration == nil)

    serverOperator.setBlockingStub = [idA: true, idB: true]
    await poller.applyBlockingChange(enabled: false, duration: 1200, scope: .all)
    #expect(timer.isRunning)
    #expect(timer.totalDuration == 1200)

    serverOperator.setBlockingStub = [idA: true]
    await poller.applyBlockingChange(enabled: false, duration: nil, scope: .server(idA))
    #expect(timer.isRunning)
    #expect(timer.totalDuration == nil)
  }

  @Test("A no-target change leaves state and countdown untouched")
  func noTargetChangeLeavesStateAndCountdownUntouched() async {
    _ = configureTwoV6Servers()
    let timer = TimerManager()
    timer.start(duration: 300)
    let poller = makePollerWithTimer(timer)

    let results = await poller.applyBlockingChange(
      enabled: false, duration: nil, scope: .noTarget)

    #expect(results.isEmpty)
    #expect(serverOperator.setBlockingCallCount == 0)
    #expect(serverOperator.getBlockingStatusCallCount == 0)
    #expect(timer.isRunning)
    #expect(timer.totalDuration == 300)
    #expect(timer.remainingSeconds == 300)
  }

  // MARK: - Auto Re-enable Detection

  @Test("poll-observed disabled→enabled fires onBlockingRestoredAutomatically")
  func pollObservedReenableFiresCallback() async {
    let id = UUID()
    serverOperator.servers = [ServerConfig(id: id, url: "http://a.local", version: .v6)]
    serverOperator.getBlockingStatusStub = [id: .success(.disabled(.remaining(300)))]
    let poller = makePoller()
    var firedIDs: Set<UUID>?
    poller.onBlockingRestoredAutomatically = { firedIDs = $0 }
    poller.startPolling()

    await scheduler.fireTick()
    #expect(firedIDs == nil)

    serverOperator.getBlockingStatusStub = [id: .success(.enabled)]
    await scheduler.fireTick()

    #expect(firedIDs == [id])
  }

  @Test("manual re-enable through applyBlockingChange never fires")
  func manualReenableDoesNotFire() async {
    let id = UUID()
    serverOperator.servers = [ServerConfig(id: id, url: "http://a.local", version: .v6)]
    serverOperator.setBlockingStub = [id: true]
    serverOperator.getBlockingStatusStub = [id: .success(.disabled(.remaining(300)))]
    let poller = makePoller()
    var fired = false
    poller.onBlockingRestoredAutomatically = { _ in fired = true }
    poller.startPolling()

    // Unblock via the funnel, then the user re-enables manually...
    await poller.applyBlockingChange(enabled: false, duration: 300, scope: .all)
    await scheduler.fireTick()
    #expect(fired == false)

    await poller.applyBlockingChange(enabled: true, duration: nil, scope: .all)
    // ...so even when the server reports enabled, the local reflection
    // already happened and no transition is observed.
    serverOperator.getBlockingStatusStub = [id: .success(.enabled)]
    await scheduler.fireTick()

    #expect(fired == false)
  }

  @Test("fires only when the last disabled server re-enables")
  func firesWhenLastDisabledServerReenables() async {
    let idA = UUID()
    let idB = UUID()
    serverOperator.servers = [
      ServerConfig(id: idA, url: "http://a.local", version: .v6),
      ServerConfig(id: idB, url: "http://b.local", version: .v6)
    ]
    serverOperator.getBlockingStatusStub = [
      idA: .success(.disabled(.remaining(300))),
      idB: .success(.disabled(.remaining(300)))
    ]
    let poller = makePoller()
    var firedIDs: Set<UUID>?
    poller.onBlockingRestoredAutomatically = { firedIDs = $0 }
    poller.startPolling()

    await scheduler.fireTick()
    #expect(firedIDs == nil)

    // One server re-enables; the unblock is still active on the other.
    serverOperator.getBlockingStatusStub = [idA: .success(.enabled), idB: .success(.disabled(.remaining(60)))]
    await scheduler.fireTick()
    #expect(firedIDs == nil)

    // The last one re-enables → exactly one event.
    serverOperator.getBlockingStatusStub = [idA: .success(.enabled), idB: .success(.enabled)]
    await scheduler.fireTick()
    #expect(firedIDs == [idB])
  }

  @Test("failed manual re-enable does not fire when a later poll sees enabled")
  func failedManualReenableDoesNotFire() async {
    let id = UUID()
    serverOperator.servers = [ServerConfig(id: id, url: "http://a.local", version: .v6)]
    serverOperator.setBlockingStub = [id: true]
    serverOperator.getBlockingStatusStub = [id: .success(.disabled(.remaining(300)))]
    let poller = makePoller()
    var fired = false
    poller.onBlockingRestoredAutomatically = { _ in fired = true }

    await poller.applyBlockingChange(enabled: false, duration: 300, scope: .all)

    // The manual re-enable attempt fails: local state is dropped, so the
    // poll observing `.enabled` is not a disabled→enabled transition.
    serverOperator.setBlockingStub = [id: false]
    await poller.applyBlockingChange(enabled: true, duration: nil, scope: .all)

    poller.startPolling()
    serverOperator.getBlockingStatusStub = [id: .success(.enabled)]
    await scheduler.fireTick()

    #expect(fired == false)
  }

  @Test("manual re-enable mid-fetch suppresses the auto-reenable event")
  func manualReenableMidFetchDoesNotFire() async {
    let id = UUID()
    serverOperator.servers = [ServerConfig(id: id, url: "http://a.local", version: .v6)]
    serverOperator.setBlockingStub = [id: true]
    serverOperator.getBlockingStatusStub = [id: .success(.disabled(.remaining(300)))]
    var resumeGate: (() -> Void)?
    serverOperator.getBlockingStatusGate = {
      await withCheckedContinuation { continuation in
        resumeGate = { continuation.resume() }
      }
    }
    let poller = makePoller()
    var fired = false
    poller.onBlockingRestoredAutomatically = { _ in fired = true }
    poller.startPolling()

    // Poll #1: snapshots .disabled, then the status fetch is held open.
    let tickTask = Task { await scheduler.fireTick() }
    await waitUntil { serverOperator.getBlockingStatusCallCount == 1 }

    // The user re-enables while the fetch is in flight.
    await poller.applyBlockingChange(enabled: true, duration: nil, scope: .all)

    // The stale fetch completes: its results must be discarded, no event.
    serverOperator.getBlockingStatusStub = [id: .success(.enabled)]
    resumeGate?()
    await tickTask.value

    #expect(fired == false)
    #expect(poller.blockingStatuses[id] == .enabled)
  }

  @Test("manual re-enable with a full poll inside the request does not fire")
  func manualReenableWithPollInsideRequestDoesNotFire() async {
    let id = UUID()
    serverOperator.servers = [ServerConfig(id: id, url: "http://a.local", version: .v6)]
    serverOperator.setBlockingStub = [id: true]
    serverOperator.getBlockingStatusStub = [id: .success(.disabled(.remaining(300)))]
    let poller = makePoller()
    poller.startPolling()
    await scheduler.fireTick()

    var fired = false
    poller.onBlockingRestoredAutomatically = { _ in fired = true }
    let gate = CallGate()
    serverOperator.setBlockingGate = { await gate.wait() }

    let manualTask = Task { _ = await poller.applyBlockingChange(enabled: true, duration: nil, scope: .all) }
    await waitUntil { gate.waitingCount == 1 }
    serverOperator.getBlockingStatusStub = [id: .success(.enabled)]
    await scheduler.fireTick()

    #expect(fired == false)
    #expect(poller.blockingStatuses[id] == .disabled(.remaining(300)))

    gate.releaseAll()
    await manualTask.value

    #expect(fired == false)
    #expect(poller.blockingStatuses[id] == .enabled)
  }

  // MARK: - Server Change Observation

  @Test("structural server change triggers poll")
  func structuralServerChangeTriggersPoll() async {
    let id = UUID()
    serverOperator.getBlockingStatusStub = [id: .success(.enabled)]
    let poller = makePoller()  // servers empty at creation

    serverOperator.servers = [ServerConfig(id: id, url: "http://a.local", version: .v6)]

    // Wait for the sink-triggered poll's observable effect, not the call count:
    // the count increments inside `getBlockingStatus()`, before the poll applies
    // the results to `blockingStatuses`.
    await waitUntil { poller.blockingStatuses[id] == .enabled }
    #expect(poller.servers.count == 1)
    #expect(poller.blockingStatuses[id] == .enabled)
  }

  @Test("non-structural change skips poll")
  func nonStructuralChangeSkipsPoll() async {
    let id = UUID()
    serverOperator.servers = [ServerConfig(id: id, url: "http://a.local", version: .v6)]
    let poller = makePoller()
    #expect(serverOperator.getBlockingStatusCallCount == 0)

    // Label-only change: same id, url, and version.
    serverOperator.servers = [ServerConfig(id: id, label: "Renamed", url: "http://a.local", version: .v6)]

    await settle()

    #expect(serverOperator.getBlockingStatusCallCount == 0)
    #expect(poller.servers.first?.label == "Renamed")
  }

  @Test("structural change prunes stale statuses")
  func structuralChangePrunesStaleStatuses() async {
    let idA = UUID()
    let idB = UUID()
    serverOperator.servers = [
      ServerConfig(id: idA, url: "http://a.local", version: .v6),
      ServerConfig(id: idB, url: "http://b.local", version: .v6)
    ]
    serverOperator.getBlockingStatusStub = [idA: .success(.enabled), idB: .success(.enabled)]
    serverOperator.getQuerySummaryStub = [
      idA: .success(QuerySummary(totalQueries: 1, totalBlocked: 0)),
      idB: .success(QuerySummary(totalQueries: 2, totalBlocked: 1))
    ]
    let poller = makePoller()
    poller.startPolling()
    await scheduler.fireTick()
    #expect(poller.connectionStatuses.count == 2)

    // Remove server B. Update the stubs FIRST so the sink-triggered poll cannot
    // re-populate B's entries; then remove the server.
    serverOperator.getBlockingStatusStub = [idA: .success(.enabled)]
    serverOperator.getQuerySummaryStub = [idA: .success(QuerySummary(totalQueries: 1, totalBlocked: 0))]
    serverOperator.servers = [ServerConfig(id: idA, url: "http://a.local", version: .v6)]

    await waitUntil { serverOperator.getBlockingStatusCallCount >= 2 }
    #expect(poller.connectionStatuses[idB] == nil)
    #expect(poller.blockingStatuses[idB] == nil)
    #expect(poller.querySummaries[idB] == nil)
    #expect(poller.servers.count == 1)
  }

  @Test("a connection change clears the previous diagnosis")
  func connectionChangeClearsPreviousDiagnosis() async {
    let id = UUID()
    serverOperator.servers = [ServerConfig(id: id, url: "https://a.local", version: .v6)]
    serverOperator.getBlockingStatusStub = [id: .failure(.tlsUntrusted)]
    let poller = makePoller()
    poller.startPolling()
    await scheduler.fireTick()
    guard case .certificateRejected? = poller.connectionStates[id] else {
      Issue.record("expected certificateRejected before the connection change")
      return
    }

    // Hold the sink-triggered poll so the cleared state is observable.
    var release: CheckedContinuation<Void, Never>?
    serverOperator.getBlockingStatusGate = {
      #expect(poller.connectionStates[id] == nil, "publishing the new connection clears its diagnosis")
      await withCheckedContinuation { release = $0 }
    }
    serverOperator.getBlockingStatusStub = [id: .failure(.network("blip"))]
    serverOperator.servers = [ServerConfig(id: id, url: "https://b.local", version: .v6)]

    await waitUntil { serverOperator.getBlockingStatusCallCount >= 2 }
    #expect(poller.connectionStates[id] == nil)
    #expect(poller.connectionStatuses[id] == nil)
    #expect(poller.blockingStatuses[id] == nil)
    #expect(poller.servers.first?.url == "https://b.local")

    release?.resume()
    await waitUntil { poller.connectionStates[id] != nil }
    guard case .unreachable? = poller.connectionStates[id] else {
      Issue.record("the new connection must start from the network failure, not the old diagnosis")
      return
    }
  }

  @Test("a label-only change keeps the diagnosis")
  func labelOnlyChangeKeepsDiagnosis() async {
    let id = UUID()
    serverOperator.servers = [ServerConfig(id: id, url: "https://a.local", version: .v6)]
    serverOperator.getBlockingStatusStub = [id: .failure(.tlsUntrusted)]
    let poller = makePoller()
    poller.startPolling()
    await scheduler.fireTick()
    guard case .certificateRejected? = poller.connectionStates[id] else {
      Issue.record("expected certificateRejected before the label change")
      return
    }

    serverOperator.servers = [
      ServerConfig(id: id, label: "Renamed", url: "https://a.local", version: .v6)
    ]
    await settle()

    guard case .certificateRejected? = poller.connectionStates[id] else {
      Issue.record("a label-only change must keep the diagnosis")
      return
    }
    #expect(poller.connectionStatuses[id] == .disconnected)
    #expect(poller.servers.first?.label == "Renamed")
  }

  @Test("a poll in flight across a connection change discards its old diagnosis")
  func inFlightPollDiscardsOldDiagnosis() async {
    let id = UUID()
    serverOperator.servers = [ServerConfig(id: id, url: "https://a.local", version: .v6)]
    serverOperator.getBlockingStatusStub = [id: .success(.enabled)]
    let poller = makePoller()
    poller.startPolling()

    var resumeFirst: (() -> Void)?
    serverOperator.getBlockingStatusGate = {
      await withCheckedContinuation { continuation in
        resumeFirst = { continuation.resume() }
      }
    }
    let tickTask = Task { await scheduler.fireTick() }
    await waitUntil { serverOperator.getBlockingStatusCallCount == 1 }

    // The old connection's check now fails with a TLS rejection while the
    // user repoints the server; the sink clears the old diagnosis.
    serverOperator.getBlockingStatusStub = [id: .failure(.tlsUntrusted)]
    var resumeSecond: (() -> Void)?
    serverOperator.getBlockingStatusGate = {
      await withCheckedContinuation { continuation in
        resumeSecond = { continuation.resume() }
      }
    }
    serverOperator.servers = [ServerConfig(id: id, url: "https://b.local", version: .v6)]
    await waitUntil { poller.servers.first?.url == "https://b.local" }
    resumeFirst?()

    // The re-poll is held open, so the stale TLS failure would be observable
    // here if the poller wrote it back.
    await waitUntil { serverOperator.getBlockingStatusCallCount == 2 }
    #expect(poller.connectionStates[id] == nil)

    serverOperator.getBlockingStatusStub = [id: .failure(.network("blip"))]
    resumeSecond?()
    await tickTask.value
    guard case .unreachable? = poller.connectionStates[id] else {
      Issue.record("the new connection must start from its own network failure")
      return
    }
  }

  @Test("a query summary from a connection that changed in flight is discarded")
  func inFlightQuerySummaryDiscardedAfterConnectionChange() async {
    let id = UUID()
    serverOperator.servers = [ServerConfig(id: id, url: "http://a.local", version: .v6)]
    serverOperator.getBlockingStatusStub = [id: .success(.enabled)]
    serverOperator.getQuerySummaryResponses = [
      [id: .success(QuerySummary(totalQueries: 100, totalBlocked: 5))]
    ]
    serverOperator.getQuerySummaryStub = [:]
    let poller = makePoller()
    poller.startPolling()

    var resumeSummary: (() -> Void)?
    serverOperator.getQuerySummaryGate = {
      await withCheckedContinuation { continuation in
        resumeSummary = { continuation.resume() }
      }
    }
    let tickTask = Task { await scheduler.fireTick() }
    await waitUntil { serverOperator.getQuerySummaryCallCount == 1 }

    // Hold the re-poll's blocking fetch so the old summary's fate is observable
    // before the new connection's summary is fetched.
    var resumeRepoll: (() -> Void)?
    serverOperator.getBlockingStatusGate = {
      await withCheckedContinuation { continuation in
        resumeRepoll = { continuation.resume() }
      }
    }
    serverOperator.servers = [ServerConfig(id: id, url: "http://b.local", version: .v6)]
    await waitUntil { poller.servers.first?.url == "http://b.local" }
    resumeSummary?()

    await waitUntil { serverOperator.getBlockingStatusCallCount == 2 }
    #expect(poller.querySummaries[id] == nil, "the cleared old summary must not reappear")

    resumeRepoll?()
    await tickTask.value
  }

  @Test("an in-flight poll records its result for an unchanged connection")
  func inFlightPollRecordsUnchangedConnectionResult() async {
    let id = UUID()
    serverOperator.servers = [ServerConfig(id: id, url: "https://a.local", version: .v6)]
    serverOperator.getBlockingStatusStub = [id: .failure(.tlsUntrusted)]
    let poller = makePoller()
    poller.startPolling()

    var resumeGate: (() -> Void)?
    serverOperator.getBlockingStatusGate = {
      await withCheckedContinuation { continuation in
        resumeGate = { continuation.resume() }
      }
    }
    let tickTask = Task { await scheduler.fireTick() }
    await waitUntil { serverOperator.getBlockingStatusCallCount == 1 }

    // A label-only change keeps the connection identity.
    serverOperator.servers = [ServerConfig(id: id, label: "Renamed", url: "https://a.local", version: .v6)]
    await waitUntil { poller.servers.first?.label == "Renamed" }
    resumeGate?()
    await tickTask.value

    guard case .certificateRejected? = poller.connectionStates[id] else {
      Issue.record("an unchanged connection must still record its result")
      return
    }
    #expect(serverOperator.getBlockingStatusCallCount == 1, "no spurious re-poll")
  }

  @Test("a structural change skipped mid-poll triggers exactly one follow-up poll")
  func structuralChangeDuringPollTriggersOneRepoll() async {
    let id = UUID()
    serverOperator.servers = [ServerConfig(id: id, url: "http://a.local", version: .v6)]
    serverOperator.getBlockingStatusStub = [id: .success(.enabled)]
    let poller = makePoller()
    poller.startPolling()

    var resumeGate: (() -> Void)?
    serverOperator.getBlockingStatusGate = {
      await withCheckedContinuation { continuation in
        resumeGate = { continuation.resume() }
      }
    }
    let tickTask = Task { await scheduler.fireTick() }
    await waitUntil { serverOperator.getBlockingStatusCallCount == 1 }

    serverOperator.servers = [ServerConfig(id: id, url: "http://b.local", version: .v6)]
    await waitUntil { poller.servers.first?.url == "http://b.local" }
    resumeGate?()
    await tickTask.value
    await settle()

    #expect(serverOperator.getBlockingStatusCallCount == 2, "one extra poll, no loop")
    #expect(poller.blockingStatuses[id] == .enabled, "the new connection is described")
  }

  @Test("a connection change that lands as a poll ends clears the old diagnosis and polls again")
  func connectionChangeAsPollEndsTriggersRepoll() async {
    let id = UUID()
    serverOperator.servers = [ServerConfig(id: id, url: "https://a.local", version: .v6)]
    serverOperator.getBlockingStatusStub = [id: .failure(.tlsUntrusted)]
    serverOperator.getQuerySummaryResponses = [[id: .failure(.network("blip"))]]
    let poller = makePoller()
    poller.startPolling()

    serverOperator.getQuerySummaryGate = {
      // The change lands before the poll resumes, so the sink has not run yet.
      serverOperator.getBlockingStatusStub = [id: .failure(.network("blip"))]
      serverOperator.servers = [ServerConfig(id: id, url: "https://b.local", version: .v6)]
    }
    await scheduler.fireTick()
    await waitUntil {
      guard poller.servers.first?.url == "https://b.local" else { return false }
      if case .unreachable? = poller.connectionStates[id] { return true }
      return false
    }

    #expect(serverOperator.getBlockingStatusCallCount == 2, "the new connection is polled at once")
    #expect(poller.servers.first?.url == "https://b.local")
    guard case .unreachable? = poller.connectionStates[id] else {
      Issue.record("the old TLS diagnosis must not describe the new connection")
      return
    }
  }

  // MARK: - Recent Blocked Refresh

  @Test("recent blocked fetch uses local client IP by default")
  func recentBlockedFetchesWithClientIP() async {
    let id = UUID()
    serverOperator.servers = [ServerConfig(id: id, url: "http://a.local", version: .v6)]
    serverOperator.getRecentBlockedStub = [
      id: .success([
        BlockedDomain(domain: "ads.com", timestamp: Date(), fromClientIp: "192.168.1.67")
      ])
    ]
    mockNetwork.stubbedIP = "192.168.1.67"
    Defaults[.showAllClientsRecentBlocked(suite: testSuite)] = false
    let poller = makePoller()
    poller.startPolling()

    await scheduler.fireTick()

    #expect(serverOperator.getRecentBlockedCallCount == 1)
    #expect(serverOperator.getRecentBlockedLastClientIp == "192.168.1.67")
    #expect(serverOperator.getRecentBlockedLastScope == .all)
    #expect(poller.recentBlocked.count == 1)
  }

  @Test("recent blocked fetch uses nil client when showAllClientsRecentBlocked is on")
  func recentBlockedFetchesWithNilClient() async {
    let id = UUID()
    serverOperator.servers = [ServerConfig(id: id, url: "http://a.local", version: .v6)]
    serverOperator.getRecentBlockedStub = [id: .success([])]
    mockNetwork.stubbedIP = "192.168.1.67"
    Defaults[.showAllClientsRecentBlocked(suite: testSuite)] = true
    let poller = makePoller()
    poller.startPolling()

    await scheduler.fireTick()

    #expect(serverOperator.getRecentBlockedCallCount == 1)
    #expect(serverOperator.getRecentBlockedLastClientIp == nil)
  }

  @Test("recent blocked fetch errors are swallowed")
  func recentBlockedErrorDoesNotThrow() async {
    let id = UUID()
    serverOperator.servers = [ServerConfig(id: id, url: "http://a.local", version: .v6)]
    mockNetwork.stubbedIP = "192.168.1.67"
    serverOperator.getRecentBlockedStub = [id: .failure(ServerError.unknown("boom"))]
    let poller = makePoller()
    poller.startPolling()

    await scheduler.fireTick()  // must complete; performPoll swallows the error

    #expect(serverOperator.getRecentBlockedCallCount == 1)
    #expect(poller.recentBlocked.isEmpty)
  }

  @Test("recent blocked keeps the other server's rows when one server fails")
  func recentBlockedKeepsRowsWhenOneServerFails() async {
    let idA = UUID()
    let idB = UUID()
    serverOperator.servers = [
      ServerConfig(id: idA, url: "http://a.local", version: .v6),
      ServerConfig(id: idB, url: "http://b.local", version: .v6)
    ]
    let row = BlockedDomain(domain: "ads.com", timestamp: Date(), fromClientIp: "1.1.1.1")
    serverOperator.getRecentBlockedStub = [
      idA: .success([row]),
      idB: .failure(.network("down"))
    ]
    Defaults[.showAllClientsRecentBlocked(suite: testSuite)] = true
    let poller = makePoller()
    poller.startPolling()

    await scheduler.fireTick()

    #expect(poller.recentBlocked == [row])
  }

  @Test("recent blocked merges duplicate domains across servers")
  func recentBlockedMergesDuplicateDomainsAcrossServers() async {
    let idA = UUID()
    let idB = UUID()
    serverOperator.servers = [
      ServerConfig(id: idA, url: "http://a.local", version: .v6),
      ServerConfig(id: idB, url: "http://b.local", version: .v6)
    ]
    let older = Date(timeIntervalSince1970: 1_000)
    let newer = Date(timeIntervalSince1970: 2_000)
    let first = BlockedDomain(domain: "ads.com", timestamp: older, fromClientIp: "1.1.1.1")
    let second = BlockedDomain(domain: "ads.com", timestamp: newer, fromClientIp: "2.2.2.2")
    serverOperator.getRecentBlockedStub = [
      idA: .success([first]),
      idB: .success([second])
    ]
    Defaults[.showAllClientsRecentBlocked(suite: testSuite)] = true
    let poller = makePoller()
    poller.startPolling()

    await scheduler.fireTick()

    #expect(poller.recentBlocked.count == 1)
    let entry = poller.recentBlocked.first
    #expect(entry?.domain == "ads.com")
    #expect(entry?.count == 2)
    #expect(entry?.timestamp == newer)
    #expect(entry?.fromClientIp == "2.2.2.2")
  }

  @Test("a cancelled poll keeps the previous recent blocked list")
  func cancelledRecentBlockedPollKeepsPreviousList() async {
    let id = UUID()
    serverOperator.servers = [ServerConfig(id: id, url: "http://a.local", version: .v6)]
    mockNetwork.stubbedIP = "192.168.1.67"
    Defaults[.showAllClientsRecentBlocked(suite: testSuite)] = true
    let previous = BlockedDomain(domain: "previous.com", timestamp: Date(), fromClientIp: "1.1.1.1")
    let next = BlockedDomain(domain: "next.com", timestamp: Date(), fromClientIp: "2.2.2.2")
    serverOperator.getRecentBlockedStub = [id: .success([previous])]
    let poller = makePoller()
    poller.startPolling()
    await scheduler.fireTick()
    #expect(poller.recentBlocked == [previous])

    let gate = CallGate()
    serverOperator.getRecentBlockedStub = [id: .success([next])]
    serverOperator.getRecentBlockedGate = { try? await gate.waitCancellable() }
    let pollTask = Task { await scheduler.fireTick() }
    await waitUntil { gate.waitingCount == 1 }

    pollTask.cancel()
    await pollTask.value

    #expect(poller.recentBlocked == [previous])
  }

  @Test("turning all clients off clears the list and polls again")
  func turningAllClientsOffClearsListAndPolls() async {
    let id = UUID()
    serverOperator.servers = [ServerConfig(id: id, url: "http://a.local", version: .v6)]
    mockNetwork.stubbedIP = "192.168.1.67"
    serverOperator.getRecentBlockedStub = [
      id: .success([
        BlockedDomain(domain: "phone.com", timestamp: Date(), fromClientIp: "192.168.1.20")
      ])
    ]
    Defaults[.showAllClientsRecentBlocked(suite: testSuite)] = true
    let poller = makePoller()
    poller.startPolling()

    await scheduler.fireTick()
    #expect(poller.recentBlocked.count == 1)

    Defaults[.showAllClientsRecentBlocked(suite: testSuite)] = false
    await waitUntil { scheduler.startCount == 2 }

    #expect(poller.recentBlocked.isEmpty)
    #expect(serverOperator.getRecentBlockedCallCount == 1)
  }

  @Test("turning all clients off during a fetch discards the result")
  func turningAllClientsOffDuringFetchDiscardsResult() async {
    let id = UUID()
    serverOperator.servers = [ServerConfig(id: id, url: "http://a.local", version: .v6)]
    mockNetwork.stubbedIP = "192.168.1.67"
    let ownRow = BlockedDomain(domain: "own.com", timestamp: Date(), fromClientIp: "192.168.1.67")
    let otherRow = BlockedDomain(domain: "phone.com", timestamp: Date(), fromClientIp: "192.168.1.20")
    Defaults[.showAllClientsRecentBlocked(suite: testSuite)] = true
    serverOperator.getRecentBlockedStub = [id: .success([otherRow])]
    let firstFetch = CallGate()
    serverOperator.getRecentBlockedGate = { await firstFetch.wait() }
    let poller = makePoller()
    poller.startPolling()
    let tickTask = Task { await scheduler.fireTick() }
    await waitUntil { firstFetch.waitingCount == 1 }

    let secondFetch = CallGate()
    serverOperator.getRecentBlockedGate = { await secondFetch.wait() }
    serverOperator.getRecentBlockedStub = [id: .success([ownRow])]
    Defaults[.showAllClientsRecentBlocked(suite: testSuite)] = false
    await settle()
    firstFetch.releaseAll()

    await waitUntil { secondFetch.waitingCount == 1 }
    #expect(poller.recentBlocked.isEmpty, "the result fetched for all clients must not be written")
    #expect(serverOperator.getRecentBlockedLastClientIp == "192.168.1.67")

    secondFetch.releaseAll()
    await tickTask.value
    #expect(poller.recentBlocked.map(\.domain) == ["own.com"])
  }

  @Test("a recent blocked result from a connection that changed in flight is discarded")
  func inFlightRecentBlockedDiscardedAfterConnectionChange() async {
    let idA = UUID()
    let idB = UUID()
    serverOperator.servers = [
      ServerConfig(id: idA, url: "http://a.local", version: .v6),
      ServerConfig(id: idB, url: "http://b.local", version: .v6)
    ]
    let rowA = BlockedDomain(domain: "a-ads.com", timestamp: Date(), fromClientIp: "1.1.1.1")
    let rowB = BlockedDomain(domain: "b-ads.com", timestamp: Date(), fromClientIp: "2.2.2.2")
    serverOperator.getRecentBlockedStub = [
      idA: .success([rowA]),
      idB: .success([rowB])
    ]
    Defaults[.showAllClientsRecentBlocked(suite: testSuite)] = true
    let firstFetch = CallGate()
    serverOperator.getRecentBlockedGate = { await firstFetch.wait() }
    let poller = makePoller()
    poller.startPolling()
    let tickTask = Task { await scheduler.fireTick() }
    await waitUntil { firstFetch.waitingCount == 1 }

    let secondFetch = CallGate()
    serverOperator.getRecentBlockedGate = { await secondFetch.wait() }
    serverOperator.servers = [
      ServerConfig(id: idA, url: "http://a-new.local", version: .v6),
      ServerConfig(id: idB, url: "http://b.local", version: .v6)
    ]
    await waitUntil { poller.servers.first?.url == "http://a-new.local" }
    firstFetch.releaseAll()

    await waitUntil { secondFetch.waitingCount == 1 }
    #expect(poller.recentBlocked == [rowB])

    secondFetch.releaseAll()
    await tickTask.value
  }

  @Test("turning all clients on keeps rows and loads all clients")
  func turningAllClientsOnKeepsRowsAndLoadsAllClients() async {
    let id = UUID()
    serverOperator.servers = [ServerConfig(id: id, url: "http://a.local", version: .v6)]
    mockNetwork.stubbedIP = "192.168.1.67"
    serverOperator.getRecentBlockedStub = [
      id: .success([
        BlockedDomain(domain: "own.com", timestamp: Date(), fromClientIp: "192.168.1.67")
      ])
    ]
    Defaults[.showAllClientsRecentBlocked(suite: testSuite)] = false
    let poller = makePoller()
    poller.startPolling()
    await scheduler.fireTick()

    Defaults[.showAllClientsRecentBlocked(suite: testSuite)] = true
    await waitUntil { scheduler.startCount == 2 }
    #expect(poller.recentBlocked.map(\.domain) == ["own.com"])

    await scheduler.fireTick()
    #expect(serverOperator.getRecentBlockedCallCount == 2)
    #expect(serverOperator.getRecentBlockedLastClientIp == nil)
  }

  @Test("no local address with all clients off empties the list without a request")
  func noLocalAddressWithAllClientsOffEmptiesListWithoutRequest() async {
    let id = UUID()
    serverOperator.servers = [ServerConfig(id: id, url: "http://a.local", version: .v6)]
    mockNetwork.stubbedIP = "192.168.1.67"
    serverOperator.getRecentBlockedStub = [
      id: .success([
        BlockedDomain(domain: "own.com", timestamp: Date(), fromClientIp: "192.168.1.67")
      ])
    ]
    Defaults[.showAllClientsRecentBlocked(suite: testSuite)] = false
    let poller = makePoller()
    poller.startPolling()
    await scheduler.fireTick()

    mockNetwork.stubbedIP = nil
    await scheduler.fireTick()

    #expect(poller.recentBlocked.isEmpty)
    #expect(serverOperator.getRecentBlockedCallCount == 1)
  }

  @Test("no local address with all clients on loads all clients")
  func noLocalAddressWithAllClientsOnLoadsAllClients() async {
    let id = UUID()
    serverOperator.servers = [ServerConfig(id: id, url: "http://a.local", version: .v6)]
    mockNetwork.stubbedIP = nil
    serverOperator.getRecentBlockedStub = [
      id: .success([
        BlockedDomain(domain: "phone.com", timestamp: Date(), fromClientIp: "192.168.1.20")
      ])
    ]
    Defaults[.showAllClientsRecentBlocked(suite: testSuite)] = true
    let poller = makePoller()
    poller.startPolling()
    await scheduler.fireTick()

    #expect(serverOperator.getRecentBlockedCallCount == 1)
    #expect(serverOperator.getRecentBlockedLastClientIp == nil)
    #expect(poller.recentBlocked.count == 1)
  }

  @Test("creating the poller starts no poll")
  func creatingPollerStartsNoPoll() async {
    serverOperator.servers = [ServerConfig(id: UUID(), url: "http://a.local", version: .v6)]
    mockNetwork.stubbedIP = "192.168.1.67"
    Defaults[.showAllClientsRecentBlocked(suite: testSuite)] = true
    let poller = makePoller()

    await settle()

    withExtendedLifetime(poller) {
      #expect(scheduler.startCount == 0)
      #expect(serverOperator.getRecentBlockedCallCount == 0)
    }
  }

  @Test("a failed poll after all clients turn off keeps the list empty")
  func failedPollAfterAllClientsOffKeepsListEmpty() async {
    let id = UUID()
    serverOperator.servers = [ServerConfig(id: id, url: "http://a.local", version: .v6)]
    mockNetwork.stubbedIP = "192.168.1.67"
    serverOperator.getRecentBlockedStub = [
      id: .success([
        BlockedDomain(domain: "phone.com", timestamp: Date(), fromClientIp: "192.168.1.20")
      ])
    ]
    Defaults[.showAllClientsRecentBlocked(suite: testSuite)] = true
    let poller = makePoller()
    poller.startPolling()

    await scheduler.fireTick()
    #expect(poller.recentBlocked.count == 1)

    Defaults[.showAllClientsRecentBlocked(suite: testSuite)] = false
    await waitUntil { scheduler.startCount == 2 }
    #expect(poller.recentBlocked.isEmpty)
    #expect(serverOperator.getRecentBlockedCallCount == 1)

    serverOperator.getRecentBlockedStub = [id: .failure(ServerError.unknown("boom"))]
    await scheduler.fireTick()

    #expect(serverOperator.getRecentBlockedCallCount == 2)
    #expect(poller.recentBlocked.isEmpty)
  }

  @Test("switching all clients back to the same value during a fetch keeps the result")
  func allClientsBackToSameValueDuringFetchKeepsResult() async {
    let id = UUID()
    serverOperator.servers = [ServerConfig(id: id, url: "http://a.local", version: .v6)]
    mockNetwork.stubbedIP = "192.168.1.67"
    serverOperator.getRecentBlockedStub = [
      id: .success([
        BlockedDomain(domain: "own.com", timestamp: Date(), fromClientIp: "192.168.1.67")
      ])
    ]
    Defaults[.showAllClientsRecentBlocked(suite: testSuite)] = false
    let firstFetch = CallGate()
    serverOperator.getRecentBlockedGate = { await firstFetch.wait() }
    let poller = makePoller()
    poller.startPolling()
    let tickTask = Task { await scheduler.fireTick() }
    await waitUntil { firstFetch.waitingCount == 1 }

    Defaults[.showAllClientsRecentBlocked(suite: testSuite)] = true
    await settle()
    Defaults[.showAllClientsRecentBlocked(suite: testSuite)] = false
    await settle()

    let secondFetch = CallGate()
    serverOperator.getRecentBlockedGate = { await secondFetch.wait() }
    firstFetch.releaseAll()

    await waitUntil { serverOperator.getRecentBlockedCallCount == 2 }
    #expect(poller.recentBlocked.map(\.domain) == ["own.com"])

    secondFetch.releaseAll()
    await tickTask.value
  }

  // MARK: - Timer Expiry

  /// Poller wired to a real (injectable) `TimerManager`, like the composition root.
  private func makePollerWithTimer(
    _ timer: TimerManager,
    sleep: @escaping (TimeInterval) async throws -> Void = unexpectedRecheckSleep,
    pollDeadlineSleep: ((TimeInterval) async throws -> Void)? = nil,
    now: (() -> ContinuousClock.Instant)? = nil
  ) -> ServerStatusPoller {
    let fixedInstant = ContinuousClock.now
    return ServerStatusPoller(
      serverOperator: serverOperator,
      networkInterface: mockNetwork,
      pollingInterval: 3600,
      defaultsSuite: testSuite,
      scheduler: scheduler,
      timerManager: timer,
      gravityUpdater: MockGravityUpdater(),
      sleep: sleep,
      pollDeadlineSleep: pollDeadlineSleep ?? deadlineSleeper.sleep,
      now: now ?? { fixedInstant }
    )
  }

  @Test("timer expiry triggers a status-only refresh and fires onBlockingRestoredAutomatically")
  func timerExpiryTriggersStatusOnlyRefresh() async {
    let id = UUID()
    serverOperator.servers = [ServerConfig(id: id, url: "http://a.local", version: .v6)]
    serverOperator.setBlockingStub = [id: true]
    serverOperator.getBlockingStatusStub = [id: .success(.disabled(.remaining(300)))]
    let timer = TimerManager()
    let poller = makePollerWithTimer(timer)
    var firedIDs: Set<UUID>?
    poller.onBlockingRestoredAutomatically = { firedIDs = $0 }

    // Time-boxed disable with an already-expired duration; the next tick must
    // re-check status immediately.
    await poller.applyBlockingChange(enabled: false, duration: 0, scope: .all)
    serverOperator.getBlockingStatusStub = [id: .success(.enabled)]

    timer.countdownTick()

    await waitUntil { firedIDs == [id] }
    #expect(timer.isRunning == false)
    // Status-only: no query summary or recent-blocked fetches.
    #expect(serverOperator.getQuerySummaryCallCount == 0)
    #expect(serverOperator.getRecentBlockedCallCount == 0)
  }

  @Test("manual re-enable cancels the timer without a status refresh")
  func manualReenableCancelDoesNotRefresh() async {
    let id = UUID()
    serverOperator.servers = [ServerConfig(id: id, url: "http://a.local", version: .v6)]
    serverOperator.setBlockingStub = [id: true]
    serverOperator.getBlockingStatusStub = [id: .success(.disabled(.remaining(300)))]
    let timer = TimerManager()
    let poller = makePollerWithTimer(timer)

    await poller.applyBlockingChange(enabled: false, duration: 0, scope: .all)
    await poller.applyBlockingChange(enabled: true, duration: nil, scope: .all)

    await settle()
    #expect(timer.isRunning == false)
    #expect(serverOperator.getBlockingStatusCallCount == 0)
  }

  @Test("timer expiry during an in-flight poll does not double-fetch")
  func timerExpiryDuringInFlightPollSkipsRefresh() async {
    let id = UUID()
    serverOperator.servers = [ServerConfig(id: id, url: "http://a.local", version: .v6)]
    serverOperator.setBlockingStub = [id: true]
    serverOperator.getBlockingStatusStub = [id: .success(.disabled(.remaining(300)))]
    // Arm the gate before the timer starts so any stray re-check suspends here.
    var resumeGate: (() -> Void)?
    serverOperator.getBlockingStatusGate = {
      await withCheckedContinuation { continuation in
        resumeGate = { continuation.resume() }
      }
    }
    let timer = TimerManager()
    let poller = makePollerWithTimer(timer)
    var firedIDs: Set<UUID>?
    poller.onBlockingRestoredAutomatically = { firedIDs = $0 }
    await poller.applyBlockingChange(enabled: false, duration: 0, scope: .all)

    // Expire the countdown while the poll's status fetch is held open: the
    // re-check must skip so the event fires exactly once.
    serverOperator.getBlockingStatusStub = [id: .success(.enabled)]
    poller.startPolling()
    let tickTask = Task { await scheduler.fireTick() }
    await waitUntil { serverOperator.getBlockingStatusCallCount == 1 }

    timer.countdownTick()
    await settle()

    resumeGate?()
    await tickTask.value

    #expect(firedIDs == [id])
    #expect(serverOperator.getBlockingStatusCallCount == 1)
  }

  @Test("poll observing a server-side disable starts the countdown from its remaining")
  func pollStartsCountdownFromServerRemaining() async {
    let id = UUID()
    serverOperator.servers = [ServerConfig(id: id, url: "http://a.local", version: .v6)]
    serverOperator.getBlockingStatusStub = [id: .success(.disabled(.remaining(300)))]
    let timer = TimerManager()
    let poller = makePollerWithTimer(timer)
    poller.startPolling()

    await scheduler.fireTick()

    #expect(timer.isRunning)
    #expect(timer.totalDuration == 300)
  }

  @Test("poll does not restart a running countdown")
  func pollDoesNotRestartRunningCountdown() async {
    let id = UUID()
    serverOperator.servers = [ServerConfig(id: id, url: "http://a.local", version: .v6)]
    serverOperator.setBlockingStub = [id: true]
    serverOperator.getBlockingStatusStub = [id: .success(.disabled(.remaining(999)))]
    let timer = TimerManager()
    let poller = makePollerWithTimer(timer)
    await poller.applyBlockingChange(enabled: false, duration: 300, scope: .all)

    poller.startPolling()
    await scheduler.fireTick()

    #expect(timer.isRunning)
    #expect(timer.totalDuration == 300)
  }

  @Test("timer expiry re-checks again while the server is still disabled")
  func timerExpiryRetriesWhileStillDisabled() async {
    let id = UUID()
    serverOperator.servers = [ServerConfig(id: id, url: "http://a.local", version: .v6)]
    serverOperator.setBlockingStub = [id: true]
    serverOperator.getBlockingStatusStub = [id: .success(.disabled(.remaining(3)))]
    var resumeSleep: (() -> Void)?
    let timer = TimerManager()
    let poller = makePollerWithTimer(timer) { _ in
      await withCheckedContinuation { continuation in
        resumeSleep = { continuation.resume() }
      }
    }
    var firedIDs: Set<UUID>?
    poller.onBlockingRestoredAutomatically = { firedIDs = $0 }

    await poller.applyBlockingChange(enabled: false, duration: 0, scope: .all)
    timer.countdownTick()  // expires → re-check #1 → still disabled → waits

    await waitUntil { resumeSleep != nil }
    serverOperator.getBlockingStatusStub = [id: .success(.enabled)]
    resumeSleep?()

    await waitUntil { firedIDs == [id] }
    #expect(serverOperator.getBlockingStatusCallCount == 2)
    #expect(timer.isRunning == false)
  }

  @Test("auto-reenable cancels a still-running countdown")
  func autoReenableCancelsRunningCountdown() async {
    let id = UUID()
    serverOperator.servers = [ServerConfig(id: id, url: "http://a.local", version: .v6)]
    serverOperator.setBlockingStub = [id: true]
    serverOperator.getBlockingStatusStub = [id: .success(.disabled(.remaining(300)))]
    let timer = TimerManager()
    let poller = makePollerWithTimer(timer)
    await poller.applyBlockingChange(enabled: false, duration: 300, scope: .all)

    // The server re-enabled externally; the next poll observes the transition.
    serverOperator.getBlockingStatusStub = [id: .success(.enabled)]
    poller.startPolling()
    await scheduler.fireTick()

    #expect(timer.isRunning == false)
  }

  @Test("expired countdown re-arms from the server remaining when still disabled")
  func timerExpiryReArmsWhenServerStillDisabled() async {
    let id = UUID()
    serverOperator.servers = [ServerConfig(id: id, url: "http://a.local", version: .v6)]
    serverOperator.setBlockingStub = [id: true]
    serverOperator.getBlockingStatusStub = [id: .success(.disabled(.remaining(60)))]
    let timer = TimerManager()
    let poller = makePollerWithTimer(timer) { _ in }
    var fired = false
    poller.onBlockingRestoredAutomatically = { _ in fired = true }

    await poller.applyBlockingChange(enabled: false, duration: 0, scope: .all)
    timer.countdownTick()  // expires → re-check → server still disabled(60)

    await waitUntil { timer.isRunning }
    #expect(timer.totalDuration == 60)
    #expect(fired == false)
  }

  @Test("expired countdown does not re-arm for near-zero remaining")
  func timerExpiryDoesNotReArmForTinyRemaining() async {
    let id = UUID()
    serverOperator.servers = [ServerConfig(id: id, url: "http://a.local", version: .v6)]
    serverOperator.setBlockingStub = [id: true]
    serverOperator.getBlockingStatusStub = [id: .success(.disabled(.remaining(3)))]
    let timer = TimerManager()
    let poller = makePollerWithTimer(timer) { _ in }

    await poller.applyBlockingChange(enabled: false, duration: 0, scope: .all)
    timer.countdownTick()  // expires → re-check → server still disabled(3)

    await settle()
    #expect(timer.isRunning == false)
  }

  @Test("poll runs an indefinite timer for indefinite disables")
  func pollStartsIndefiniteTimerForIndefiniteDisable() async {
    let id = UUID()
    serverOperator.servers = [ServerConfig(id: id, url: "http://a.local", version: .v6)]
    serverOperator.getBlockingStatusStub = [id: .success(.disabled(.indefinite))]
    let timer = TimerManager()
    let poller = makePollerWithTimer(timer)
    poller.startPolling()

    await scheduler.fireTick()

    #expect(timer.isRunning == true)
    #expect(timer.totalDuration == nil)
    #expect(timer.remainingSeconds == 0)
  }

  @Test("poll runs an indefinite timer for unknown timers")
  func pollStartsIndefiniteTimerForUnknownTimer() async {
    let id = UUID()
    serverOperator.servers = [ServerConfig(id: id, url: "http://a.local", version: .v6)]
    serverOperator.getBlockingStatusStub = [id: .success(.disabled(.unknown))]
    let timer = TimerManager()
    let poller = makePollerWithTimer(timer)
    poller.startPolling()

    await scheduler.fireTick()

    #expect(timer.isRunning == true)
    #expect(timer.totalDuration == nil)
  }

  @Test("an unknown timer wins over another server's remaining time")
  func unknownTimerWinsOverAnotherServersRemaining() async {
    let idA = UUID()
    let idB = UUID()
    serverOperator.servers = [
      ServerConfig(id: idA, url: "http://a.local", version: .v6),
      ServerConfig(id: idB, url: "http://b.local", version: .v6)
    ]
    serverOperator.getBlockingStatusStub = [
      idA: .success(.disabled(.unknown)),
      idB: .success(.disabled(.remaining(120)))
    ]
    let timer = TimerManager()
    let poller = makePollerWithTimer(timer)
    poller.startPolling()

    await scheduler.fireTick()

    #expect(timer.isRunning == true)
    #expect(timer.totalDuration == nil)
  }

  @Test("a repeated indefinite report does not restart the timer")
  func repeatedIndefiniteReportDoesNotRestartTimer() async {
    let id = UUID()
    serverOperator.servers = [ServerConfig(id: id, url: "http://a.local", version: .v6)]
    serverOperator.getBlockingStatusStub = [id: .success(.disabled(.indefinite))]
    let timer = TimerManager()
    let poller = makePollerWithTimer(timer)
    poller.startPolling()

    await scheduler.fireTick()
    #expect(timer.isRunning == true)

    var changes = 0
    let cancellable = timer.objectWillChange.sink { _ in changes += 1 }
    defer { cancellable.cancel() }
    await scheduler.fireTick()

    #expect(changes == 0)
    #expect(timer.isRunning == true)
  }

  @Test("applyBlockingChange starts and cancels the indefinite timer")
  func applyBlockingChangeStartsIndefiniteTimer() async {
    let id = UUID()
    serverOperator.servers = [ServerConfig(id: id, url: "http://a.local", version: .v6)]
    serverOperator.setBlockingStub = [id: true]
    let timer = TimerManager()
    let poller = makePollerWithTimer(timer)

    await poller.applyBlockingChange(enabled: false, duration: nil, scope: .all)
    #expect(timer.isRunning == true)
    #expect(timer.totalDuration == nil)
    #expect(poller.blockingStatuses[id] == .disabled(.indefinite))

    await poller.applyBlockingChange(enabled: true, duration: nil, scope: .all)
    #expect(timer.isRunning == false)
  }

  @Test("applyBlockingChange starts no timer when every server fails", arguments: [nil, 300] as [TimeInterval?])
  func applyBlockingChangeStartsNoTimerWhenAllFail(duration: TimeInterval?) async {
    let id = UUID()
    serverOperator.servers = [ServerConfig(id: id, url: "http://a.local", version: .v6)]
    serverOperator.setBlockingStub = [id: false]
    let timer = TimerManager()
    let poller = makePollerWithTimer(timer)

    await poller.applyBlockingChange(enabled: false, duration: duration, scope: .all)

    #expect(timer.isRunning == false)
  }

  @Test("applyBlockingChange starts the indefinite timer when one server succeeds")
  func applyBlockingChangeStartsIndefiniteTimerWhenOneServerSucceeds() async {
    let idA = UUID()
    let idB = UUID()
    serverOperator.servers = [
      ServerConfig(id: idA, url: "http://a.local", version: .v6),
      ServerConfig(id: idB, url: "http://b.local", version: .v6)
    ]
    serverOperator.setBlockingStub = [idA: false, idB: true]
    let timer = TimerManager()
    let poller = makePollerWithTimer(timer)

    await poller.applyBlockingChange(enabled: false, duration: nil, scope: .all)

    #expect(timer.isRunning == true)
    #expect(timer.totalDuration == nil)
  }

  @Test("poll runs the indefinite timer when only the second server is disabled")
  func pollStartsIndefiniteTimerForSecondServer() async {
    let idA = UUID()
    let idB = UUID()
    serverOperator.servers = [
      ServerConfig(id: idA, url: "http://a.local", version: .v6),
      ServerConfig(id: idB, url: "http://b.local", version: .v6)
    ]
    serverOperator.getBlockingStatusStub = [
      idA: .success(.enabled),
      idB: .success(.disabled(.indefinite))
    ]
    let timer = TimerManager()
    let poller = makePollerWithTimer(timer)
    poller.startPolling()

    await scheduler.fireTick()

    #expect(timer.isRunning == true)
    #expect(timer.totalDuration == nil)
  }

  @Test("poll prefers an indefinite disable over a time-boxed countdown")
  func pollPrefersIndefiniteOverTimedCountdown() async {
    let idA = UUID()
    let idB = UUID()
    serverOperator.servers = [
      ServerConfig(id: idA, url: "http://a.local", version: .v6),
      ServerConfig(id: idB, url: "http://b.local", version: .v6)
    ]
    serverOperator.getBlockingStatusStub = [
      idA: .success(.disabled(.remaining(120))),
      idB: .success(.disabled(.indefinite))
    ]
    let timer = TimerManager()
    let poller = makePollerWithTimer(timer)
    poller.startPolling()

    await scheduler.fireTick()

    #expect(timer.isRunning == true)
    #expect(timer.totalDuration == nil)
  }

  @Test("an indefinite timer survives another server going time-boxed")
  func pollKeepsIndefiniteTimerWhenAnotherServerGoesTimed() async {
    let idA = UUID()
    let idB = UUID()
    serverOperator.servers = [
      ServerConfig(id: idA, url: "http://a.local", version: .v6),
      ServerConfig(id: idB, url: "http://b.local", version: .v6)
    ]
    serverOperator.getBlockingStatusStub = [
      idA: .success(.disabled(.indefinite)),
      idB: .success(.enabled)
    ]
    let timer = TimerManager()
    let poller = makePollerWithTimer(timer)
    poller.startPolling()

    await scheduler.fireTick()
    #expect(timer.totalDuration == nil)

    serverOperator.getBlockingStatusStub = [
      idA: .success(.disabled(.indefinite)),
      idB: .success(.disabled(.remaining(120)))
    ]
    await scheduler.fireTick()

    #expect(timer.isRunning == true)
    #expect(timer.totalDuration == nil)
  }

  @Test("poll replaces a running countdown for an indefinite report")
  func pollReplacesRunningCountdownForIndefiniteReport() async {
    let id = UUID()
    serverOperator.servers = [ServerConfig(id: id, url: "http://a.local", version: .v6)]
    serverOperator.setBlockingStub = [id: true]
    let timer = TimerManager()
    let poller = makePollerWithTimer(timer)

    await poller.applyBlockingChange(enabled: false, duration: 300, scope: .all)
    serverOperator.getBlockingStatusStub = [id: .success(.disabled(.indefinite))]
    poller.startPolling()
    await scheduler.fireTick()

    #expect(timer.isRunning == true)
    #expect(timer.totalDuration == nil)
  }

  @Test("a poll started during a manual timed disable does not replace the new countdown")
  func pollStartedDuringManualTimedDisableDoesNotReplaceCountdown() async {
    let id = UUID()
    serverOperator.servers = [ServerConfig(id: id, url: "http://a.local", version: .v6)]
    serverOperator.setBlockingStub = [id: true]
    serverOperator.getBlockingStatusStub = [id: .success(.disabled(.indefinite))]
    let timer = TimerManager()
    let poller = makePollerWithTimer(timer)
    let setBlockingGate = CallGate()
    let statusGate = CallGate()
    serverOperator.setBlockingGate = { await setBlockingGate.wait() }
    serverOperator.getBlockingStatusGate = { await statusGate.wait() }

    let manualTask = Task { _ = await poller.applyBlockingChange(enabled: false, duration: 300, scope: .all) }
    await waitUntil { setBlockingGate.waitingCount == 1 }
    poller.startPolling()
    let tickTask = Task { await scheduler.fireTick() }
    await waitUntil { statusGate.waitingCount == 1 }

    setBlockingGate.releaseAll()
    await manualTask.value
    statusGate.releaseAll()
    await tickTask.value

    #expect(timer.isRunning == true)
    #expect(timer.totalDuration == 300)
    #expect(poller.blockingStatuses[id] == .disabled(.remaining(300)))
  }

  @Test("an indefinite report wins over another server's countdown")
  func indefiniteReportWinsOverAnotherServersCountdown() async {
    let idA = UUID()
    let idB = UUID()
    serverOperator.servers = [
      ServerConfig(id: idA, url: "http://a.local", version: .v6),
      ServerConfig(id: idB, url: "http://b.local", version: .v6)
    ]
    serverOperator.setBlockingStub = [idA: true, idB: true]
    let timer = TimerManager()
    let poller = makePollerWithTimer(timer)

    await poller.applyBlockingChange(enabled: false, duration: 300, scope: .all)
    serverOperator.getBlockingStatusStub = [
      idA: .success(.disabled(.remaining(250))),
      idB: .success(.disabled(.indefinite))
    ]
    poller.startPolling()
    await scheduler.fireTick()

    #expect(timer.isRunning == true)
    #expect(timer.totalDuration == nil)
  }

  @Test("a countdown returns after an indefinite report")
  func countdownReturnsAfterIndefiniteReport() async {
    let id = UUID()
    serverOperator.servers = [ServerConfig(id: id, url: "http://a.local", version: .v6)]
    serverOperator.setBlockingStub = [id: true]
    let timer = TimerManager()
    let poller = makePollerWithTimer(timer)

    await poller.applyBlockingChange(enabled: false, duration: 300, scope: .all)
    serverOperator.getBlockingStatusStub = [id: .success(.disabled(.indefinite))]
    poller.startPolling()
    await scheduler.fireTick()
    #expect(timer.totalDuration == nil)

    serverOperator.getBlockingStatusStub = [id: .success(.disabled(.remaining(120)))]
    await scheduler.fireTick()

    #expect(timer.isRunning == true)
    #expect(timer.totalDuration == 120)
  }

  @Test("a re-enable after an indefinite report clears the replaced countdown")
  func reenableAfterReplacedCountdownClearsTimer() async {
    let id = UUID()
    serverOperator.servers = [ServerConfig(id: id, url: "http://a.local", version: .v6)]
    serverOperator.setBlockingStub = [id: true]
    let timer = TimerManager()
    let poller = makePollerWithTimer(timer)
    var restoredCount = 0
    poller.onBlockingRestoredAutomatically = { _ in restoredCount += 1 }

    await poller.applyBlockingChange(enabled: false, duration: 300, scope: .all)
    serverOperator.getBlockingStatusStub = [id: .success(.disabled(.indefinite))]
    poller.startPolling()
    await scheduler.fireTick()
    #expect(timer.totalDuration == nil)

    serverOperator.getBlockingStatusStub = [id: .success(.enabled)]
    await scheduler.fireTick()

    #expect(timer.isRunning == false)
    #expect(restoredCount == 1)
  }

  @Test("a running countdown is not replaced by an unknown timer")
  func pollLeavesRunningCountdownForUnknownTimer() async {
    let id = UUID()
    serverOperator.servers = [ServerConfig(id: id, url: "http://a.local", version: .v6)]
    serverOperator.setBlockingStub = [id: true]
    let timer = TimerManager()
    let poller = makePollerWithTimer(timer)

    await poller.applyBlockingChange(enabled: false, duration: 300, scope: .all)
    #expect(timer.isRunning == true)
    #expect(timer.totalDuration == 300)

    // A v5 server behind a proxy can hide its timer file, so its report is
    // `.disabled(.unknown)`; the menu-started countdown must survive it.
    serverOperator.getBlockingStatusStub = [id: .success(.disabled(.unknown))]
    poller.startPolling()
    await scheduler.fireTick()

    #expect(timer.isRunning == true)
    #expect(timer.totalDuration == 300)

    // A later time-boxed report must not restart it either.
    serverOperator.getBlockingStatusStub = [id: .success(.disabled(.remaining(600)))]
    await scheduler.fireTick()

    #expect(timer.isRunning == true)
    #expect(timer.totalDuration == 300)
  }

  @Test("an unknown timer does not replace another server's countdown")
  func unknownTimerKeepsCountdownWithTwoServers() async {
    let idA = UUID()
    let idB = UUID()
    serverOperator.servers = [
      ServerConfig(id: idA, url: "http://a.local", version: .v6),
      ServerConfig(id: idB, url: "http://b.local", version: .v6)
    ]
    serverOperator.setBlockingStub = [idA: true, idB: true]
    let timer = TimerManager()
    let poller = makePollerWithTimer(timer)

    await poller.applyBlockingChange(enabled: false, duration: 300, scope: .all)
    serverOperator.getBlockingStatusStub = [
      idA: .success(.disabled(.unknown)),
      idB: .success(.disabled(.remaining(600)))
    ]
    poller.startPolling()
    await scheduler.fireTick()

    #expect(timer.isRunning == true)
    #expect(timer.totalDuration == 300)
  }

  @Test("countdown expiry hands over to the indefinite timer")
  func countdownExpiryHandsOverToIndefiniteTimer() async {
    let idA = UUID()
    let idB = UUID()
    serverOperator.servers = [
      ServerConfig(id: idA, url: "http://a.local", version: .v6),
      ServerConfig(id: idB, url: "http://b.local", version: .v6)
    ]
    serverOperator.setBlockingStub = [idA: true, idB: true]
    let timer = TimerManager()
    let poller = makePollerWithTimer(timer) { _ in }

    await poller.applyBlockingChange(enabled: false, duration: 0, scope: .all)
    #expect(timer.totalDuration != nil)

    serverOperator.getBlockingStatusStub = [
      idA: .success(.disabled(.indefinite)),
      idB: .success(.enabled)
    ]
    timer.countdownTick()

    await waitUntil { timer.isRunning }
    #expect(timer.totalDuration == nil)
  }

  @Test("poll-observed re-enable cancels the indefinite timer")
  func pollObservedReenableCancelsIndefiniteTimer() async {
    let id = UUID()
    serverOperator.servers = [ServerConfig(id: id, url: "http://a.local", version: .v6)]
    serverOperator.getBlockingStatusStub = [id: .success(.disabled(.indefinite))]
    let timer = TimerManager()
    let poller = makePollerWithTimer(timer)
    poller.startPolling()

    await scheduler.fireTick()
    #expect(timer.isRunning == true)

    serverOperator.getBlockingStatusStub = [id: .success(.enabled)]
    await scheduler.fireTick()

    #expect(timer.isRunning == false)
  }

  @Test("indefinite timer clears after a failed poll and a later re-enable")
  func pollAfterFailedPollCancelsIndefiniteTimer() async {
    let id = UUID()
    serverOperator.servers = [ServerConfig(id: id, url: "http://a.local", version: .v6)]
    serverOperator.getBlockingStatusStub = [id: .success(.disabled(.indefinite))]
    let timer = TimerManager()
    let poller = makePollerWithTimer(timer)
    poller.startPolling()

    await scheduler.fireTick()
    #expect(timer.isRunning == true)

    // A failed poll drops the server's status; the indefinite timer must not outlive it.
    serverOperator.getBlockingStatusStub = [id: .failure(.network("down"))]
    await scheduler.fireTick()
    #expect(timer.isRunning == false)

    // The server comes back re-enabled: ∞ stays cleared.
    serverOperator.getBlockingStatusStub = [id: .success(.enabled)]
    await scheduler.fireTick()

    #expect(timer.isRunning == false)
  }

  @Test("a time-boxed disable replaces a running indefinite timer")
  func pollReplacesIndefiniteTimerWithTimedCountdown() async {
    let id = UUID()
    serverOperator.servers = [ServerConfig(id: id, url: "http://a.local", version: .v6)]
    serverOperator.getBlockingStatusStub = [id: .success(.disabled(.indefinite))]
    let timer = TimerManager()
    let poller = makePollerWithTimer(timer)
    poller.startPolling()

    await scheduler.fireTick()
    #expect(timer.totalDuration == nil)

    serverOperator.getBlockingStatusStub = [id: .success(.disabled(.remaining(120)))]
    await scheduler.fireTick()

    #expect(timer.isRunning == true)
    #expect(timer.totalDuration == 120)
  }

  @Test("an indefinite timer stays while a server has a short time-boxed disable")
  func pollKeepsIndefiniteTimerForShortTimedDisable() async {
    let id = UUID()
    serverOperator.servers = [ServerConfig(id: id, url: "http://a.local", version: .v6)]
    serverOperator.getBlockingStatusStub = [id: .success(.disabled(.indefinite))]
    let timer = TimerManager()
    let poller = makePollerWithTimer(timer)
    poller.startPolling()

    await scheduler.fireTick()
    #expect(timer.isRunning == true)
    #expect(timer.totalDuration == nil)

    // A short remaining time is inside the re-check window: the server is still
    // disabled, so the indefinite timer must not be cancelled.
    serverOperator.getBlockingStatusStub = [id: .success(.disabled(.remaining(3)))]
    await scheduler.fireTick()
    #expect(timer.isRunning == true)
    #expect(timer.totalDuration == nil)

    serverOperator.getBlockingStatusStub = [id: .success(.enabled)]
    await scheduler.fireTick()

    #expect(timer.isRunning == false)
  }

  @Test("removing the last server cancels the indefinite timer")
  func removingLastServerCancelsIndefiniteTimer() async {
    let id = UUID()
    serverOperator.servers = [ServerConfig(id: id, url: "http://a.local", version: .v6)]
    serverOperator.getBlockingStatusStub = [id: .success(.disabled(.indefinite))]
    let timer = TimerManager()
    let poller = makePollerWithTimer(timer)
    poller.startPolling()

    await scheduler.fireTick()
    #expect(timer.isRunning == true)

    serverOperator.servers = []

    await waitUntil { timer.isRunning == false }
  }

  // MARK: - Gravity Delegation

  @Test("applyGravityUpdate forwards the updater's outcomes")
  func applyGravityUpdateForwardsOutcomes() async {
    let id = UUID()
    let mockUpdater = MockGravityUpdater()
    mockUpdater.updateAndWaitResult = [id: .succeeded]
    let poller = makePoller(gravityUpdater: mockUpdater)

    let outcomes = await poller.applyGravityUpdate()

    #expect(outcomes == [id: .succeeded])
    #expect(mockUpdater.updateAndWaitCallCount == 1)
  }

  @Test("startGravityUpdateIfIdle forwards its scope and returns the updater's answer")
  func startGravityUpdateIfIdleForwardsScope() {
    let mockUpdater = MockGravityUpdater()
    mockUpdater.startUpdateIfIdleStub = .busy
    let poller = makePoller(gravityUpdater: mockUpdater)
    let scope = ServerScope.server(UUID())

    #expect(poller.startGravityUpdateIfIdle(scope: scope) == .busy)
    #expect(mockUpdater.startUpdateIfIdleLastScope == scope)
  }

  @Test("forwards isGravityUpdating and gravityCompletedAt from the updater")
  func forwardsGravityState() async {
    let id = UUID()
    let completedAt = Date(timeIntervalSince1970: 1_000)
    let mockUpdater = MockGravityUpdater()
    mockUpdater.isUpdating = true
    mockUpdater.completedAt = [id: completedAt]
    let poller = makePoller(gravityUpdater: mockUpdater)

    #expect(poller.isGravityUpdating)
    #expect(poller.gravityCompletedAt == [id: completedAt])
  }

  @Test("removing a server drops its gravity completion record")
  func removingServerDropsGravityCompletionRecord() async {
    let id = UUID()
    serverOperator.servers = [ServerConfig(id: id, url: "http://a.local", version: .v6)]
    serverOperator.getQuerySummaryResponses = [
      [
        id: .success(
          QuerySummary(totalQueries: 1, totalBlocked: 0, gravityLastUpdated: Date(timeIntervalSince1970: 1_000)))
      ],
      [
        id: .success(
          QuerySummary(totalQueries: 1, totalBlocked: 0, gravityLastUpdated: Date(timeIntervalSince1970: 2_000)))
      ]
    ]
    serverOperator.refreshBlocklistsStub = [id: .success(())]
    let poller = makePoller(
      gravityUpdater: LiveGravityUpdater(serverOperator: serverOperator, sleep: SleepRecorder().sleep))
    _ = await poller.applyGravityUpdate()
    #expect(poller.gravityCompletedAt[id] != nil)

    serverOperator.servers = []
    await settle()

    #expect(poller.gravityCompletedAt.isEmpty)
  }
}

import Combine
import Defaults
import Foundation
import OSLog

// swiftlint:disable file_length

/// A successful manual blocking change confirmed locally until its timer ends.
private struct ConfirmedBlockingChange {
  let serverIDs: Set<UUID>
  let confirmedStatus: BlockingStatus
  let confirmedAt: ContinuousClock.Instant

  /// Returns the status at `instant`, or nil once a time-boxed pause has ended.
  func status(at instant: ContinuousClock.Instant) -> BlockingStatus? {
    guard case .disabled(.remaining(let duration)) = confirmedStatus else { return confirmedStatus }
    let remaining = duration - (instant - confirmedAt) / .seconds(1)
    guard remaining > 0 else { return nil }
    return .disabled(.remaining(remaining))
  }
}

@MainActor
public final class ServerStatusPoller: ObservableObject {
  // MARK: - Published state

  @Published public private(set) var servers: [ServerConfig] = []
  @Published public private(set) var connectionStatuses: [UUID: ConnectionStatus] = [:]
  @Published public private(set) var blockingStatuses: [UUID: BlockingStatus] = [:]
  @Published public private(set) var querySummaries: [UUID: QuerySummary] = [:]
  @Published public private(set) var lastPollError: String?
  @Published public private(set) var recentBlocked: [BlockedDomain] = []
  @Published public private(set) var connectionStates: [UUID: ServerConnectionState] = [:]
  @Published public private(set) var checkingServerIDs: Set<UUID> = []

  /// Fired when a poll observes blocking flip `.disabled` → `.enabled` without
  /// a manual action (manual toggles reflect locally and never trigger this).
  /// Fires once, when the last disabled server re-enables.
  public var onBlockingRestoredAutomatically: ((Set<UUID>) -> Void)?

  /// True while the gravity trigger phase runs.
  public var isGravityUpdating: Bool { gravityUpdater.isUpdating }

  /// App-observed gravity completion times, clamped into the menu's
  /// staleness subtext (see `GravityUpdating.completedAt`).
  public var gravityCompletedAt: [UUID: Date] { gravityUpdater.completedAt }

  // MARK: - Injected dependencies

  public let serverOperator: any ServerOperating
  public let networkInterface: any LocalIPAddressProviding
  private let defaultsSuite: UserDefaults
  /// Owns the gravity update state machine (trigger/verify/watchdog) and the
  /// app-observed completion times; delegating keeps blocking/polling logic
  /// separate and makes the gravity path testable in isolation.
  private let gravityUpdater: any GravityUpdating
  /// Owns the countdown pill (start/cancel on blocking changes) so every
  /// caller — menu actions and shortcuts — behaves identically. The status
  /// fetch also re-syncs it from the servers' reported disable timers, and an
  /// indefinite report replaces a running countdown.
  let timerManager: TimerManager
  private let scheduler: any PollScheduler
  private let pollingInterval: TimeInterval
  private let sleep: (TimeInterval) async throws -> Void
  /// Upper bound for one whole poll or one unblock re-check. On the deadline the
  /// operation is cancelled and its results are discarded; the poll slot frees
  /// when the cancelled requests end, which URLSession does promptly.
  private let pollTimeout: TimeInterval
  private let pollDeadlineSleep: (TimeInterval) async throws -> Void
  private let now: () -> ContinuousClock.Instant
  private let logger = Logger(subsystem: Logger.appSubsystem, category: "status-monitor")

  // MARK: - Private state

  private var lastSuccessfulCheck: [UUID: Date] = [:]
  /// Bumped after every manual `applyBlockingChange` request; status fetches
  /// discard their results when it changes while they run.
  private var blockingChangeGeneration = 0
  /// Count of manual `applyBlockingChange` requests still in flight; status
  /// fetches discard their results while any is running.
  private var blockingChangesInFlight = 0
  private var cancellables = Set<AnyCancellable>()
  private var isPolling = false
  /// Set when a structural server change arrives mid-poll; consumed by one
  /// extra poll so the new connection is described promptly.
  private var pendingRepoll = false

  /// How long the timer-end re-check keeps polling after the countdown ends
  /// before falling back to the scheduled poll cadence.
  private static let unblockRecheckAttempts = 6
  private static let unblockRecheckInterval: TimeInterval = 2

  public init(
    serverOperator: any ServerOperating,
    networkInterface: any LocalIPAddressProviding,
    pollingInterval: TimeInterval,
    defaultsSuite: UserDefaults = .standard,
    scheduler: any PollScheduler,
    timerManager: TimerManager,
    gravityUpdater: any GravityUpdating,
    sleep: @escaping (TimeInterval) async throws -> Void = { try await sleepForSeconds($0) },
    pollTimeout: TimeInterval = 60,
    pollDeadlineSleep: @escaping (TimeInterval) async throws -> Void = { try await sleepForSeconds($0) },
    now: @escaping () -> ContinuousClock.Instant = { ContinuousClock.now }
  ) {
    self.serverOperator = serverOperator
    self.networkInterface = networkInterface
    self.defaultsSuite = defaultsSuite
    self.pollingInterval = pollingInterval
    self.scheduler = scheduler
    self.timerManager = timerManager
    self.sleep = sleep
    self.pollTimeout = pollTimeout
    self.pollDeadlineSleep = pollDeadlineSleep
    self.now = now
    self.gravityUpdater = gravityUpdater
    self.servers = serverOperator.servers
    self.lastSuccessfulCheck = Dictionary(
      uniqueKeysWithValues: serverOperator.servers.map { ($0.id, Date()) }
    )

    // Re-check blocking status when the countdown ends instead of waiting for the next poll.
    timerManager.onEnded = { [weak self] in
      guard let self else { return }
      Task { await self.refreshBlockingStatusesIfIdle() }
    }

    serverOperator.serversPublisher
      .dropFirst()
      .receive(on: DispatchQueue.main)
      .sink { [weak self] newServers in
        guard let self else { return }

        let structuralChange =
          !newServers.elementsEqual(self.servers) { $0.hasSameConnection(as: $1) }

        let keptIDs = Self.retainedIDs(of: newServers, replacing: self.servers)
        self.connectionStatuses = self.connectionStatuses.filter { keptIDs.contains($0.key) }
        self.blockingStatuses = self.blockingStatuses.filter { keptIDs.contains($0.key) }
        self.querySummaries = self.querySummaries.filter { keptIDs.contains($0.key) }
        self.connectionStates = self.connectionStates.filter { keptIDs.contains($0.key) }
        self.lastSuccessfulCheck = self.lastSuccessfulCheck.filter { keptIDs.contains($0.key) }
        self.gravityUpdater.prune(keeping: keptIDs)
        self.servers = newServers
        guard structuralChange else { return }
        if self.isPolling {
          self.pendingRepoll = true
        } else {
          Task { await self.performPoll() }
        }
      }
      .store(in: &cancellables)

    observeAllClientsSetting()
  }

  /// Follows the all-clients setting so turning it off clears the stale list and
  /// polls again.
  private func observeAllClientsSetting() {
    Defaults.publisher(.showAllClientsRecentBlocked(suite: defaultsSuite), options: [])
      .receive(on: DispatchQueue.main)
      .sink { [weak self] change in
        guard let self else { return }
        if !change.newValue {
          self.recentBlocked = []
        }
        self.pollNow()
      }
      .store(in: &cancellables)
  }

  // MARK: - Polling Control

  public func startPolling() {
    guard !scheduler.isRunning else { return }
    startTicking()
  }

  public func stopPolling() {
    scheduler.stop()
  }

  /// Refreshes the menu now. A poll already in flight owns the poll slot, so
  /// this queues one follow-up poll instead of restarting the scheduler, which
  /// would cancel the in-flight requests and misreport a healthy server.
  public func pollNow() {
    guard !isPolling else {
      pendingRepoll = true
      return
    }
    startTicking()
  }

  private func startTicking() {
    scheduler.start(interval: pollingInterval) { [weak self] in
      await self?.performPoll()
    }
  }

  // MARK: - Blocking Operations

  /// Applies a blocking toggle to the servers in `scope` and reflects the new
  /// state locally, so the menu dot doesn't wait for the next poll.
  ///
  /// The funnel for all blocking changes — prefer this over calling
  /// `serverOperator.setBlocking(...)` directly. An all-servers change drives
  /// the timer directly: a time-boxed disable shows a countdown, an indefinite
  /// disable runs with no countdown, and a re-enable cancels it. A change to one
  /// server re-reads every server's status and recalculates the shared countdown.
  /// - Returns: Per-server success/failure results (discardable).
  @discardableResult
  public func applyBlockingChange(
    enabled: Bool,
    duration: TimeInterval?,
    scope: ServerScope
  ) async -> [UUID: Bool] {
    switch scope {
    case .server(let id):
      guard serverOperator.servers.contains(where: { $0.id == id }) else {
        return [id: false]
      }
    case .noTarget:
      return [:]
    case .all:
      break
    }

    // A connection edit during the request means its result belongs to the old
    // connection.
    let connectionSnapshot = serverOperator.servers
    // Hold off status fetches while the request runs so a manual toggle can't be
    // misattributed as an automatic re-enable.
    blockingChangesInFlight += 1
    let results = await serverOperator.setBlocking(enabled: enabled, duration: duration, scope: scope)
    let confirmedAt = now()
    // Discard fetches that overlapped the request: they can still hold the old
    // server state and would overwrite this manual result.
    blockingChangesInFlight -= 1
    blockingChangeGeneration += 1
    let unchangedIDs = Self.unchangedIDs(from: connectionSnapshot, current: serverOperator.servers)
    let activeResults = results.filter { unchangedIDs.contains($0.key) }
    let pausedBefore = pausedServerIDs()
    applyLocalBlockingResults(enabled: enabled, duration: duration, results: activeResults)

    guard scope != .all else {
      updateTimerAfterAllServersChange(enabled: enabled, duration: duration, results: activeResults)
      return results
    }

    let confirmed = ConfirmedBlockingChange(
      serverIDs: Set(activeResults.compactMap { id, success in success ? id : nil }),
      confirmedStatus: blockingStatus(enabled: enabled, duration: duration),
      confirmedAt: confirmedAt
    )
    let generation = blockingChangeGeneration
    await fetchBlockingStatuses(confirmed: confirmed, syncsCountdown: false)
    guard blockingChangeGeneration == generation, blockingChangesInFlight == 0 else {
      return results
    }
    let stillUnchangedIDs = Self.unchangedIDs(from: connectionSnapshot, current: serverOperator.servers)
    let pausedBeforeChange = pausedBefore.intersection(stillUnchangedIDs)
    recalculateCountdown(pausedBefore: pausedBeforeChange)
    return results
  }

  /// Starts a gravity update for the servers in `scope` via the injected
  /// `gravityUpdater`.
  public func startGravityUpdateIfIdle(scope: ServerScope) -> GravityUpdateStart {
    gravityUpdater.startUpdateIfIdle(scope: scope)
  }

  /// Triggers a gravity update on all servers via the injected
  /// `gravityUpdater` and reports per-server outcomes. The funnel for gravity
  /// updates — prefer this over calling `serverOperator.refreshBlocklists(scope:)` directly.
  @discardableResult
  public func applyGravityUpdate() async -> [UUID: GravityUpdateOutcome] {
    await gravityUpdater.updateAndWait(scope: .all)
  }

  /// Manual retry: one authoritative check for a single server, applied
  /// immediately (the same first-failure onset as polling). The result lets
  /// the UI relabel "Retry" → "Edit connection" on failure.
  public func refreshServer(id: UUID) async -> ServerConnectionState {
    guard !checkingServerIDs.contains(id) else {
      return connectionStates[id] ?? .unreachable(lastSeen: lastSuccessfulCheck[id])
    }
    checkingServerIDs.insert(id)
    defer { checkingServerIDs.remove(id) }

    let connectionSnapshot = servers
    guard let result = await serverOperator.checkServer(id: id) else {
      return connectionStates[id] ?? .unreachable(lastSeen: lastSuccessfulCheck[id])
    }
    // The connection changed while the check was in flight. The sink already
    // cleared this id's state, so the old result must not be written back.
    guard Self.unchangedIDs(from: connectionSnapshot, current: servers).contains(id) else {
      return connectionStates[id] ?? .unreachable(lastSeen: lastSuccessfulCheck[id])
    }

    switch result {
    case .success(let status):
      lastSuccessfulCheck[id] = Date()
      connectionStates[id] = .healthy
      connectionStatuses[id] = .connected
      blockingStatuses[id] = status
      return .healthy
    case .failure(let error):
      switch ServerCheckFailure.classify(error) {
      case .auth(let reason):
        return recordFailedCheck(.authError(reason: reason), for: id)
      case .unreachable:
        // A network blip must not erase a stronger, actionable diagnosis.
        if let current = connectionStates[id], current.isActionable { return current }
        return recordFailedCheck(.unreachable(lastSeen: lastSuccessfulCheck[id]), for: id)
      case .certificateRejected:
        // TLS failed before authentication, so this replaces an authError.
        return recordFailedCheck(.certificateRejected(lastSeen: lastSuccessfulCheck[id]), for: id)
      case .unsupported:
        // The server responded, it just can't do the requested operation —
        // not an auth or connectivity failure, so leave the row as-is.
        return connectionStates[id] ?? .unreachable(lastSeen: lastSuccessfulCheck[id])
      }
    }
  }

  /// Applies a failed check to the menu state: flips the row state, marks the
  /// connection disconnected, and drops the blocking status. Returns `state`.
  private func recordFailedCheck(_ state: ServerConnectionState, for id: UUID) -> ServerConnectionState {
    connectionStates[id] = state
    connectionStatuses[id] = .disconnected
    blockingStatuses.removeValue(forKey: id)
    return state
  }

  // MARK: - Polling Implementation

  private func performPoll() async {
    guard !isPolling else { return }
    isPolling = true
    await runWithPollDeadline { await self.pollOnce() }
    // The task group awaits every child, so the poll has really stopped here.
    isPolling = false
    guard pendingRepoll else { return }
    pendingRepoll = false
    await performPoll()
  }

  /// Runs a poll-slot operation — a normal poll or the unblock re-check —
  /// against the whole-poll deadline. A deadline win cancels the operation,
  /// whose discarded results are stopped by its cancellation guards.
  private func runWithPollDeadline(_ operation: @escaping @MainActor () async -> Void) async {
    await withTaskGroup(of: Void.self) { group in
      group.addTask { await operation() }
      group.addTask { await self.sleepForPollDeadline() }
      _ = await group.next()
      group.cancelAll()
    }
  }

  /// Keeps the non-Sendable `pollDeadlineSleep` out of the `@Sendable` child.
  /// Cancellation is the expected end when the operation finishes first.
  private func sleepForPollDeadline() async {
    do {
      try await pollDeadlineSleep(pollTimeout)
    } catch {
      return
    }
    logger.warning("Poll timed out after \(self.pollTimeout) s; results discarded")
  }

  private func pollOnce() async {
    guard !servers.isEmpty else {
      connectionStatuses = [:]
      blockingStatuses = [:]
      querySummaries = [:]
      recentBlocked = []
      lastPollError = nil
      connectionStates = [:]
      lastSuccessfulCheck = [:]
      // No server is left to report a disable, so an indefinite timer must not outlive it.
      syncCountdownWithServerRemaining()
      return
    }

    logger.debug("Polling all servers...")
    await fetchBlockingStatuses()
    guard !Task.isCancelled else { return }

    // Get query summaries from all servers in parallel. Same staleness rule as
    // the blocking fetch: a changed connection's old summary must not reappear.
    let summarySnapshot = servers
    let summaryResults = await serverOperator.getQuerySummary(scope: .all)
    // A cancelled request reports as a network failure; its results must not
    // clear summaries that still describe the server.
    guard !Task.isCancelled else { return }
    let unchangedSummaryIDs = Self.unchangedIDs(from: summarySnapshot, current: servers)
    for (id, result) in summaryResults where unchangedSummaryIDs.contains(id) {
      if case .success(let summary) = result {
        querySummaries[id] = summary
      } else {
        querySummaries.removeValue(forKey: id)
      }
    }

    servers = serverOperator.servers

    // Fetch recent blocked domains across all servers
    guard !Task.isCancelled else { return }
    await refreshRecentBlocked()
  }

  /// Refreshes the recently blocked list for the current all-clients setting.
  private func refreshRecentBlocked() async {
    let clientIP = networkInterface.localIPAddress()
    let showAll = Defaults[.showAllClientsRecentBlocked(suite: defaultsSuite)]
    // A request with no client filter returns every client, so skip it when the
    // menu must show only this Mac's rows.
    if !showAll, clientIP == nil {
      recentBlocked = []
      return
    }
    let interval = DateInterval(start: Date().addingTimeInterval(-3600), end: Date())
    let serverSnapshot = servers
    let results = await serverOperator.getRecentBlocked(
      forClientIp: showAll ? nil : clientIP,
      interval: interval,
      scope: .all
    )
    // A cancelled poll keeps the list it had.
    guard !Task.isCancelled else { return }
    // The setting changed during the fetch, so the result describes the old scope.
    guard Defaults[.showAllClientsRecentBlocked(suite: defaultsSuite)] == showAll else { return }
    let unchangedIDs = Self.unchangedIDs(from: serverSnapshot, current: servers)
    var rows: [BlockedDomain] = []
    for (id, result) in results where unchangedIDs.contains(id) {
      switch result {
      case .success(let blocked):
        rows.append(contentsOf: blocked)
      case .failure(let error):
        let label = serverOperator.displayLabel(for: id) ?? id.uuidString
        logger.warning(
          "getRecentBlocked failed on \(label): \(ServerError.logDescription(for: error), privacy: .public)"
        )
      }
    }
    recentBlocked = BlockedDomain.merged(rows)
  }

  /// Re-checks blocking status on countdown end, under the same whole-poll
  /// deadline as a normal poll; skips while a poll is in flight to avoid
  /// double-firing `onBlockingRestoredAutomatically`. The server's own timer can
  /// outlive the local countdown by a few seconds (timer resets, tick latency),
  /// so re-check briefly until it actually re-enables.
  private func refreshBlockingStatusesIfIdle() async {
    guard !isPolling else { return }
    isPolling = true
    await runWithPollDeadline { await self.runUnblockRecheck() }
    isPolling = false
    // A menu open during the re-check queued a poll it could not start.
    guard pendingRepoll else { return }
    pendingRepoll = false
    await performPoll()
  }

  /// Re-checks until the server re-enables or the attempts run out, stopping as
  /// soon as the deadline cancels it. Split out so the caller consumes a repoll
  /// queued while the re-check held the poll slot.
  private func runUnblockRecheck() async {
    logger.debug("Unblock countdown ended — re-checking blocking status")
    for attempt in 0..<Self.unblockRecheckAttempts {
      await fetchBlockingStatuses()
      guard !Task.isCancelled else { return }
      if !hasDisabledServers() { return }
      if attempt < Self.unblockRecheckAttempts - 1 {
        try? await sleep(Self.unblockRecheckInterval)
      }
    }
  }

  /// Fetches blocking status for all servers, firing `onBlockingRestoredAutomatically`
  /// on a poll-observed disabled→enabled transition. A confirmed status replaces
  /// the fresh result for that server. When `syncsCountdown` is false the caller
  /// recalculates the countdown from the fresh states itself.
  private func fetchBlockingStatuses(
    confirmed: ConfirmedBlockingChange? = nil,
    syncsCountdown: Bool = true
  ) async {
    let generation = blockingChangeGeneration
    // Results for a server whose connection changes mid-fetch describe the old
    // connection; the sink already cleared that id's state.
    let connectionSnapshot = servers
    let blockingResults = await serverOperator.getBlockingStatus(scope: .all)
    // A cancelled request reports as a network failure; its results must not
    // flip a healthy row to unreachable.
    guard !Task.isCancelled else { return }
    // A manual toggle is in flight or landed mid-fetch: its local reflection is
    // authoritative, and applying the stale results could misreport a manual
    // re-enable as an automatic one.
    guard blockingChangesInFlight == 0, generation == blockingChangeGeneration else { return }
    let activeIDs = Set(serverOperator.servers.map(\.id))
    let unchangedIDs = Self.unchangedIDs(from: connectionSnapshot, current: servers)
      .intersection(activeIDs)
    var effectiveResults = blockingResults
    if let confirmed {
      let instant = now()
      for id in confirmed.serverIDs where unchangedIDs.contains(id) {
        if let status = confirmed.status(at: instant) {
          effectiveResults[id] = .success(status)
        }
      }
    }
    // Snapshot after the await so an overlapping read cannot report the same
    // automatic re-enable again; confirmed servers are handled explicitly.
    let previouslyDisabledIDs = pausedServerIDs().subtracting(confirmed?.serverIDs ?? [])
    for (id, result) in effectiveResults where unchangedIDs.contains(id) {
      applyBlockingResult(result, for: id)
    }
    syncConnectionStatusesFromStates()
    notifyIfAutoReenabled(previousDisabledIDs: previouslyDisabledIDs)
    if syncsCountdown {
      syncCountdownWithServerRemaining()
    }
  }

  /// Applies one status result to its row.
  private func applyBlockingResult(_ result: Result<BlockingStatus, ServerError>, for id: UUID) {
    switch result {
    case .success(let status):
      lastSuccessfulCheck[id] = Date()
      connectionStates[id] = .healthy
      blockingStatuses[id] = status
    case .failure(let error):
      // First failure flips the row immediately with its classification.
      // Keep the stronger signal: never downgrade a confirmed authError or
      // certificateRejected row to unreachable over transient network
      // failures — the re-auth or trust affordance must not silently
      // disappear. A success resets the row.
      let keepsStrongerSignal = connectionStates[id]?.isActionable == true
      if keepsStrongerSignal, ServerCheckFailure.classify(error) == .unreachable {
        return
      }
      switch ServerCheckFailure.classify(error) {
      case .auth(let reason):
        connectionStates[id] = .authError(reason: reason)
      case .unreachable:
        connectionStates[id] = .unreachable(lastSeen: lastSuccessfulCheck[id])
      case .certificateRejected:
        connectionStates[id] = .certificateRejected(lastSeen: lastSuccessfulCheck[id])
      case .unsupported:
        // Server responded but can't do the operation — not a connectivity
        // or auth failure, so leave the row as-is.
        return
      }
      blockingStatuses.removeValue(forKey: id)
    }
  }

  /// Derives the menu's `connectionStatuses` from the row state. Only touches
  /// ids that already have a row state — pre-poll behavior is unchanged.
  private func syncConnectionStatusesFromStates() {
    for (id, state) in connectionStates {
      switch state {
      case .healthy:
        connectionStatuses[id] = .connected
      case .authError, .unreachable, .certificateRejected:
        connectionStatuses[id] = .disconnected
      }
    }
  }
}

extension ServerStatusPoller {
  /// Applies the timer side of an all-servers blocking change.
  private func updateTimerAfterAllServersChange(
    enabled: Bool,
    duration: TimeInterval?,
    results: [UUID: Bool]
  ) {
    // Cancel on re-enable. Otherwise run the timer for the disable: time-boxed
    // disables show a countdown, indefinite ones run with no countdown (duration
    // nil). Nothing starts when every server failed to apply the change.
    if enabled {
      timerManager.cancel()
    } else if results.values.contains(true) {
      timerManager.start(duration: duration)
    }
  }

  /// Returns the status a successful blocking change confirms for one server.
  private func blockingStatus(enabled: Bool, duration: TimeInterval?) -> BlockingStatus {
    if enabled {
      return .enabled
    }
    if let duration {
      return .disabled(.remaining(duration))
    }
    return .disabled(.indefinite)
  }

  /// Reflects a blocking change in the local server state.
  private func applyLocalBlockingResults(
    enabled: Bool,
    duration: TimeInterval?,
    results: [UUID: Bool]
  ) {
    for (id, success) in results {
      if success {
        blockingStatuses[id] = blockingStatus(enabled: enabled, duration: duration)
        connectionStatuses[id] = .connected
        connectionStates[id] = .healthy
      } else {
        connectionStatuses[id] = .disconnected
        blockingStatuses.removeValue(forKey: id)
      }
    }
  }

  /// IDs whose current status reports a disabled state.
  private func pausedServerIDs() -> Set<UUID> {
    Set(
      blockingStatuses.compactMap { id, status in
        if case .disabled = status { return id }
        return nil
      })
  }
}

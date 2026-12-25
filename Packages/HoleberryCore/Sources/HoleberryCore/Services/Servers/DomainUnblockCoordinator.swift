import Combine
import Foundation
import OSLog

/// One server's domain-unblock workflow: temporary records, expiry, retries,
/// reconciliation, ownership checks, lost-response recovery, and the per-domain gate.
/// Internal: no public API may return this type or reach its domain operations.
@MainActor
final class DomainUnblockCoordinator {
  let serverID: UUID
  let connection: ServerConnection
  let reachability: any NetworkReachabilityMonitoring
  let storage: any TempUnblockStoring
  let policy: any DomainUnblockPolicy
  let notificationCenter: NotificationCenter
  let backoffIntervals: [TimeInterval]
  let sleep: (TimeInterval) async throws -> Void
  let spawner: any BackgroundTaskSpawning
  let now: () -> Date
  let logger = Logger(subsystem: Logger.appSubsystem, category: "temp-unblock")
  private let retrySleep: @Sendable (Duration) async throws -> Void
  private var cancellables = Set<AnyCancellable>()

  var activeRecords: [TempUnblockRecord] = []
  var expiryTasks: [String: Task<Void, Never>] = [:]
  var retryTasks: [String: Task<Void, Never>] = [:]
  private var reconcileTask: Task<Void, Never>?
  /// Set by `start()`. A second start does nothing.
  private(set) var started = false
  /// Set by `stop()`. Background work stops for good; a user call that finishes
  /// later still saves its outcome for the next launch.
  var stopped = false
  /// Set by `revertAndForget()`. Records are deleted and may never be written again.
  private(set) var forgotten = false
  /// Normalized domains of unblock calls still running. A duplicate call returns
  /// `.inProgress` while its key is present.
  private var inProgress: Set<String> = []
  // A present key holds the domain across network awaits, with FIFO waiters.
  var domainWaiters: [String: [CheckedContinuation<Void, Never>]] = [:]
  /// Record UUIDs whose removal has left its sleep and is inside `attemptRemoval`.
  /// `stop()` leaves these tasks running so their DELETE is not cancelled.
  var activeRemovals: Set<String> = []
  /// Running unblock calls, reconciles, and removals. `revertAndForget()` drains this.
  private(set) var runningWork = 0
  private var drainWaiters: [CheckedContinuation<Void, Never>] = []

  init(
    serverID: UUID,
    connection: ServerConnection,
    reachability: any NetworkReachabilityMonitoring,
    store: any TempUnblockStoring,
    policy: any DomainUnblockPolicy,
    notificationCenter: NotificationCenter = .default,
    backoffIntervals: [TimeInterval] = [10, 30, 120, 600],
    retrySleep: @escaping @Sendable (Duration) async throws -> Void = {
      try await ContinuousClock().sleep(for: $0)
    },
    sleep: @escaping (TimeInterval) async throws -> Void = { try await sleepForSeconds($0) },
    spawner: any BackgroundTaskSpawning = LiveBackgroundTaskSpawner(),
    now: @escaping () -> Date = Date.init
  ) {
    self.serverID = serverID
    self.connection = connection
    self.reachability = reachability
    self.storage = store
    self.policy = policy
    self.notificationCenter = notificationCenter
    self.backoffIntervals = backoffIntervals
    self.retrySleep = retrySleep
    self.sleep = sleep
    self.spawner = spawner
    self.now = now
  }

  /// Restores this server's records and reconciles them with the server once.
  /// Idempotent; does nothing after `stop()`.
  func start() {
    guard !started, !stopped else { return }
    started = true
    reachability.events
      .sink { [weak self] event in
        guard let self, event == .available else { return }
        self.retryPendingRemovals()
      }
      .store(in: &cancellables)
    activeRecords = restoreFromStorage()
    saveRecords()
    if !activeRecords.isEmpty {
      let records = activeRecords
      reconcileTask = spawner.spawn { [weak self] in await self?.reconcileWithServer(records) }
    }
  }

  /// Cancels expiry and retry work that is still sleeping. Work already running
  /// (an unblock call, a reconcile, or a removal inside `attemptRemoval`) finishes,
  /// saves its outcome, and starts no new timer. Repeated calls are no-ops.
  func stop() {
    guard !stopped else { return }
    stopped = true
    cancellables.removeAll()
    for uuid in Array(expiryTasks.keys) where !activeRemovals.contains(uuid) {
      expiryTasks.removeValue(forKey: uuid)?.cancel()
    }
    for uuid in Array(retryTasks.keys) where !activeRemovals.contains(uuid) {
      retryTasks.removeValue(forKey: uuid)?.cancel()
    }
  }

  /// Marks one unblock call, reconcile, or removal as running.
  func beginWork() {
    runningWork += 1
  }

  /// Ends one running unit and resumes every drain waiter when none remain.
  func endWork() {
    runningWork -= 1
    guard runningWork == 0 else { return }
    let waiters = drainWaiters
    drainWaiters.removeAll()
    for waiter in waiters {
      waiter.resume()
    }
  }

  /// Waits until every tracked unit of work has finished.
  func waitForRunningWork() async {
    guard runningWork > 0 else { return }
    await withCheckedContinuation { drainWaiters.append($0) }
  }

  @discardableResult
  func unblockDomain(_ domain: String, duration: TimeInterval?) async throws -> DomainUnblockOutcome {
    try Task.checkCancellation()
    guard !stopped else { throw CancellationError() }
    let key = policy.identity(for: domain)
    // MainActor serializes this insertion, but calls can overlap across awaits.
    // Hold the key through retries and timer persistence: duplicates skip silently
    // (first request wins), while other domain keys can proceed.
    guard inProgress.insert(key).inserted else { return .inProgress }
    beginWork()
    defer {
      inProgress.remove(key)
      endWork()
    }

    let identity = try policy.validatedIdentity(for: domain)
    try Task.checkCancellation()
    let token = policy.makeToken()
    return try await withRetry(.destructive, sleep: retrySleep) {
      try await self.attemptUnblock(identity, duration: duration, token: token)
    }
  }

  /// Reverts each active temporary unblock once after its server is deleted,
  /// then deletes the stored records.
  ///
  /// Stops background work and drains every running unit first, so nothing can
  /// save records after the key is removed. Each remaining record gets one
  /// removal attempt under its domain gate, with the same client lease and v6
  /// ownership rule as expiry. There is no retry and no
  /// `.domainUnblockExpired` notification; a failure is only logged. The
  /// records key is deleted even when the server is unreachable, which leaves
  /// any such domain allowlisted on the Pi-hole.
  func revertAndForget() async {
    stop()
    await waitForRunningWork()
    if !started {
      activeRecords = restoreFromStorage()
    }
    let records = activeRecords
    await withTaskGroup(of: Void.self) { group in
      for record in records {
        group.addTask {
          await self.revertRecord(record)
        }
      }
    }
    storage.removeTemporaryUnblocks(for: serverID)
    activeRecords = []
    forgotten = true
  }

  private func revertRecord(_ record: TempUnblockRecord) async {
    await acquireDomain(record.domain)
    defer { releaseDomain(record.domain) }
    let outcome = await attemptRemoval(record)
    logger.info("Revert on delete: \(String(describing: outcome), privacy: .public) for \(record.domain)")
  }
}

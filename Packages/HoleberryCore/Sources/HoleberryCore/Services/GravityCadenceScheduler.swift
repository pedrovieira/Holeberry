import Combine
import Defaults
import Foundation

/// Single owner of "what counts as due" for automatic gravity updates.
/// Launch, wake, and the internal one-shot timer all funnel through `checkNow()`.
@MainActor
public protocol GravityCadenceScheduling: AnyObject {
  /// Check for a due run at launch (covers cold launch + a missed cadence
  /// while quit). Wake observation is wired by the app layer.
  func start()
  /// Call when the user changes the cadence in Settings.
  func cadenceDidChange()
  /// The one due-check. Safe to call from launch, wake, and the timer.
  func checkNow()
}

/// Default `GravityCadenceScheduling`; one per process, wired at the
/// composition root.
@MainActor
public final class LiveGravityCadenceScheduler: GravityCadenceScheduling {
  private let defaultsSuite: UserDefaults
  private let reachability: any NetworkReachabilityMonitoring
  private let now: () -> Date
  private let sleep: (TimeInterval) async throws -> Void
  private let triggerUpdate: @MainActor () async -> [UUID: GravityUpdateOutcome]
  private let onOutcomes: @MainActor ([UUID: GravityUpdateOutcome]) -> Void

  private var pendingTask: Task<Void, Never>?
  private var reachabilitySubscription: AnyCancellable?
  private var checkInFlight = false

  /// Minimum re-fire distance; prevents wake + timer racing into a tight loop.
  private static let minimumFireDelay: TimeInterval = 60

  public init(
    defaultsSuite: UserDefaults = .standard,
    reachability: any NetworkReachabilityMonitoring,
    now: @escaping () -> Date = { Date() },
    sleep: @escaping (TimeInterval) async throws -> Void = { try await sleepForSeconds($0) },
    triggerUpdate: @escaping @MainActor () async -> [UUID: GravityUpdateOutcome],
    onOutcomes: @escaping @MainActor ([UUID: GravityUpdateOutcome]) -> Void
  ) {
    self.defaultsSuite = defaultsSuite
    self.reachability = reachability
    self.now = now
    self.sleep = sleep
    self.triggerUpdate = triggerUpdate
    self.onOutcomes = onOutcomes
  }

  public func start() {
    if reachabilitySubscription == nil {
      reachabilitySubscription = reachability.events
        .sink { [weak self] event in
          guard let self, event == .available else { return }
          self.checkNow()
        }
    }
    checkNow()
  }

  public func cadenceDidChange() {
    let cadence = Defaults[.gravityUpdateCadence(suite: defaultsSuite)]
    guard let interval = cadence.intervalSeconds else {
      pendingTask?.cancel()
      pendingTask = nil
      Defaults[.gravityUpdateNextDue(suite: defaultsSuite)] = nil
      return
    }
    // The first automatic update fires one full interval from enabling.
    Defaults[.gravityUpdateNextDue(suite: defaultsSuite)] = now().addingTimeInterval(interval)
    armTimer(interval: interval)
  }

  public func checkNow() {
    let cadence = Defaults[.gravityUpdateCadence(suite: defaultsSuite)]
    guard let interval = cadence.intervalSeconds else { return }  // .never
    guard !checkInFlight else { return }  // in-flight run re-arms itself
    let due = Defaults[.gravityUpdateNextDue(suite: defaultsSuite)] ?? .distantPast
    guard now() >= due else {
      armTimer(interval: interval)
      return
    }
    guard reachability.isConnected else { return }
    runUpdate(cadence: cadence, interval: interval)
  }

  /// Runs one update, then re-arms if the cadence is unchanged. Anchoring
  /// `nextDue` to NOW (not the missed date) is the "catch up once" rule.
  private func runUpdate(cadence: GravityUpdateCadence, interval: TimeInterval) {
    checkInFlight = true
    Task { [weak self] in
      guard let self else { return }
      defer { self.checkInFlight = false }
      let pathGeneration = self.reachability.pathGeneration
      let outcomes = await self.triggerUpdate()
      if self.wasInterruptedAndEveryServerFailed(since: pathGeneration, outcomes: outcomes) {
        if Defaults[.gravityUpdateCadence(suite: self.defaultsSuite)] == cadence {
          self.armTimer(interval: interval)
        }
        return
      }
      if Defaults[.gravityUpdateCadence(suite: self.defaultsSuite)] == cadence {
        Defaults[.gravityUpdateNextDue(suite: self.defaultsSuite)] =
          self.now().addingTimeInterval(interval)
        self.armTimer(interval: interval)
      }
      // Failure also advances nextDue — avoids hammering an unreachable server.
      self.onOutcomes(outcomes)
    }
  }

  /// The servers did not get a fair attempt, so the update stays due.
  private func wasInterruptedAndEveryServerFailed(
    since pathGeneration: Int,
    outcomes: [UUID: GravityUpdateOutcome]
  ) -> Bool {
    guard reachability.wasInterrupted(since: pathGeneration), !outcomes.isEmpty else { return false }
    return outcomes.values.allSatisfy { outcome in
      if case .failed = outcome { return true }
      return false
    }
  }

  private func armTimer(interval: TimeInterval) {
    pendingTask?.cancel()
    let due = Defaults[.gravityUpdateNextDue(suite: defaultsSuite)] ?? now().addingTimeInterval(interval)
    let fireIn = max(due.timeIntervalSince(now()), Self.minimumFireDelay)
    pendingTask = Task { [weak self] in
      guard let self else { return }
      try? await self.sleep(fireIn)
      guard !Task.isCancelled else { return }
      self.checkNow()
    }
  }
}

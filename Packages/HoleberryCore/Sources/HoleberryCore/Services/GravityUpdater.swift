import Foundation
import OSLog

/// Result of a gravity update attempt for a single server.
public enum GravityUpdateOutcome: Equatable, Sendable {
  /// Request completed and the server's gravity timestamp moved.
  case succeeded
  /// Request completed but the gravity timestamp did not move — the update
  /// likely failed server-side.
  case noChange
  /// The request itself failed (network, auth, server error).
  case failed(ServerError)
}

/// The result of asking to start a gravity update.
public enum GravityUpdateStart: Equatable, Sendable {
  /// A new update started; await its task for per-server outcomes.
  case started(Task<[UUID: GravityUpdateOutcome], Never>)
  /// The running update covers every requested server.
  case alreadyRunning
  /// The running update does not cover every requested server.
  case busy
}

/// Owns the gravity update state machine (trigger → verify → re-check →
/// watchdog) and its observed completion times.
@MainActor
public protocol GravityUpdating: AnyObject {
  /// True while an update runs (trigger + verification).
  var isUpdating: Bool { get }

  /// Servers the running update covers; empty when no update runs.
  var updatingServerIDs: Set<UUID> { get }

  /// App-observed completion times; display clamps to these.
  var completedAt: [UUID: Date] { get }

  /// Starts a gravity update on the servers in `scope`, reserving them before
  /// returning. Answers at once and never waits. `.alreadyRunning` means the
  /// running update covers every requested server; `.busy` means it does not.
  func startUpdateIfIdle(scope: ServerScope) -> GravityUpdateStart

  /// Triggers a gravity update on the servers in `scope` and verifies timestamps
  /// moved; unsupported servers are ignored. A request covered by the running
  /// update returns no results; one it does not cover waits, then tries again.
  @discardableResult
  func updateAndWait(scope: ServerScope) async -> [UUID: GravityUpdateOutcome]

  /// Drops recorded state for servers that no longer exist.
  func prune(keeping serverIDs: Set<UUID>)
}

/// Default `GravityUpdating` implementation; one per process, owned by `ServerStatusPoller`.
@MainActor
public final class LiveGravityUpdater: GravityUpdating {
  public private(set) var isUpdating = false
  public private(set) var updatingServerIDs: Set<UUID> = []
  public private(set) var completedAt: [UUID: Date] = [:]

  /// The update that reserves `updatingServerIDs`, cleared by its task before
  /// the task returns its result.
  private var runningUpdate: Task<[UUID: GravityUpdateOutcome], Never>?

  private let logger = Logger(subsystem: Logger.appSubsystem, category: "gravity")
  private let serverOperator: any ServerOperating
  private let sleep: (TimeInterval) async throws -> Void
  /// Hard cap: URLSession's timeout is idle-only. Above the v6 request's 900s
  /// timeout, so the watchdog catches only slow-but-alive streams.
  private let gravityTriggerTimeout: TimeInterval
  /// FTL refreshes cached `last_update` on a ~1s tick; wait this long before re-verifying.
  private static let gravityVerificationDelay: TimeInterval = 2

  public init(
    serverOperator: any ServerOperating,
    sleep: @escaping (TimeInterval) async throws -> Void = { try await sleepForSeconds($0) },
    gravityTriggerTimeout: TimeInterval = 16 * 60
  ) {
    self.serverOperator = serverOperator
    self.sleep = sleep
    self.gravityTriggerTimeout = gravityTriggerTimeout
  }

  public func startUpdateIfIdle(scope: ServerScope) -> GravityUpdateStart {
    let serverIDs = Set(scope.select(from: serverOperator.servers).map(\.id))
    guard !serverIDs.isEmpty else {
      return .started(Task<[UUID: GravityUpdateOutcome], Never> { [:] })
    }
    if !updatingServerIDs.isEmpty {
      return updatingServerIDs.isSuperset(of: serverIDs) ? .alreadyRunning : .busy
    }
    updatingServerIDs = serverIDs
    let task: Task<[UUID: GravityUpdateOutcome], Never> = Task { [weak self] in
      guard let self else { return [:] }
      let outcomes = await self.triggerAndVerify(scope: scope, serverIDs: serverIDs)
      self.updatingServerIDs = []
      self.runningUpdate = nil
      return outcomes
    }
    runningUpdate = task
    return .started(task)
  }

  @discardableResult
  public func updateAndWait(scope: ServerScope) async -> [UUID: GravityUpdateOutcome] {
    while true {
      switch startUpdateIfIdle(scope: scope) {
      case .started(let task):
        return await task.value
      case .alreadyRunning:
        return [:]
      case .busy:
        guard let runningUpdate else { return [:] }
        _ = await runningUpdate.value
      }
    }
  }

  /// Sends the update request, then checks that each server's gravity
  /// timestamp moved. The caller has already reserved the servers.
  private func triggerAndVerify(
    scope: ServerScope,
    serverIDs: Set<UUID>
  ) async -> [UUID: GravityUpdateOutcome] {
    // Fresh before-snapshot
    let beforeSummaries =
      (await serverOperator.getQuerySummary(scope: scope)).compactMapValues { try? $0.get() }

    isUpdating = true
    defer { isUpdating = false }

    let results = await triggerGravityWithWatchdog(
      serverIDs: serverIDs, scope: scope, timeout: gravityTriggerTimeout)

    // Unsupported servers must never be reported as failures.
    let actionableResults = results.filter { _, result in
      guard case .failure(let error) = result else { return true }
      if case .unsupported = error { return false }
      return true
    }

    // A failed trigger is already final; only successful triggers need
    // timestamp verification, so skip the summary round-trip when none ran.
    let hasSuccessfulTrigger = actionableResults.values.contains { result in
      if case .success = result { return true }
      return false
    }
    guard hasSuccessfulTrigger else {
      return computeGravityOutcomes(
        results: actionableResults,
        beforeSummaries: beforeSummaries,
        afterSummaries: [:]
      )
    }

    // Re-fetch summaries so outcomes compare against post-run data.
    var afterSummaries =
      (await serverOperator.getQuerySummary(scope: scope)).compactMapValues { try? $0.get() }

    // FTL can lag; re-check once after a short delay when movement isn't confirmed.
    if needsGravityRecheck(
      results: actionableResults,
      beforeSummaries: beforeSummaries,
      afterSummaries: afterSummaries
    ) {
      try? await sleep(Self.gravityVerificationDelay)
      let refreshed =
        (await serverOperator.getQuerySummary(scope: scope)).compactMapValues { try? $0.get() }
      for (id, summary) in refreshed {
        afterSummaries[id] = summary
      }
    }

    return computeGravityOutcomes(
      results: actionableResults,
      beforeSummaries: beforeSummaries,
      afterSummaries: afterSummaries
    )
  }

  public func prune(keeping serverIDs: Set<UUID>) {
    completedAt = completedAt.filter { serverIDs.contains($0.key) }
  }

  /// Maps results to outcomes, recording app-observed completion times.
  private func computeGravityOutcomes(
    results: [UUID: Result<Void, ServerError>],
    beforeSummaries: [UUID: QuerySummary],
    afterSummaries: [UUID: QuerySummary]
  ) -> [UUID: GravityUpdateOutcome] {
    var outcomes: [UUID: GravityUpdateOutcome] = [:]
    for (id, result) in results {
      switch result {
      case .success:
        // A failed or missing summary cannot confirm the run.
        guard let after = afterSummaries[id] else {
          outcomes[id] = .failed(.network("Could not verify gravity update. Check the Pi-hole web interface"))
          continue
        }
        let beforeValue = beforeSummaries[id]?.gravityLastUpdated
        let afterValue = after.gravityLastUpdated
        if beforeValue != afterValue {
          outcomes[id] = .succeeded
          completedAt[id] = Date()
        } else {
          outcomes[id] = .noChange
        }
      case .failure(let error):
        outcomes[id] = .failed(error)
      }
    }
    return outcomes
  }

  /// Whether a successful trigger's timestamp movement still needs re-verifying.
  private func needsGravityRecheck(
    results: [UUID: Result<Void, ServerError>],
    beforeSummaries: [UUID: QuerySummary],
    afterSummaries: [UUID: QuerySummary]
  ) -> Bool {
    results.contains { id, result in
      guard case .success = result else { return false }
      let before = beforeSummaries[id]?.gravityLastUpdated
      let after = afterSummaries[id]?.gravityLastUpdated
      return after == nil || after == before
    }
  }

  /// Runs the trigger against the watchdog; on timeout the request is cancelled and every server fails.
  private func triggerGravityWithWatchdog(
    serverIDs: Set<UUID>,
    scope: ServerScope,
    timeout: TimeInterval
  ) async -> [UUID: Result<Void, ServerError>] {
    do {
      return try await withThrowingTaskGroup(of: [UUID: Result<Void, ServerError>].self) { group in
        // Via `self` so the non-Sendable operations object stays off the `@Sendable` child.
        group.addTask { await self.serverOperator.refreshBlocklists(scope: scope) }
        group.addTask {
          try await self.sleepForGravityTimeout(timeout)
          throw ServerError.unknown(
            "timed out after \(Int(timeout / 60)) minutes — may still finish on the Pi-hole; check its web interface"
          )
        }
        guard let first = try await group.next() else {
          throw ServerError.unknown("Gravity trigger produced no result")
        }
        group.cancelAll()
        return first
      }
    } catch {
      // Watchdog fired or the trigger was cancelled: report and move on.
      logger.warning(
        "Gravity trigger aborted: \(ServerError.logDescription(for: error), privacy: .public)"
      )
      let serverError = error as? ServerError ?? ServerError.unknown(error.localizedDescription)
      return Dictionary(uniqueKeysWithValues: serverIDs.map { ($0, .failure(serverError)) })
    }
  }

  /// Keeps the non-Sendable `sleep` out of the `@Sendable` watchdog task.
  private func sleepForGravityTimeout(_ timeout: TimeInterval) async throws {
    try await sleep(timeout)
  }
}

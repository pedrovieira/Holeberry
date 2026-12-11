import Foundation
import HoleberryCore

/// A `BackgroundTaskSpawning` double that records every task it starts so tests
/// can await the work deterministically.
///
/// Do not call `waitUntilIdle()` while an injected sleeper is parked: a parked
/// sleep never finishes, so the wait never returns.
@MainActor
public final class TrackingTaskSpawner: BackgroundTaskSpawning {
  private var tasks: [Task<Void, Never>] = []
  private var awaitedCount = 0

  /// Number of tasks spawned so far.
  public private(set) var spawnCount = 0

  public init() {}

  @discardableResult
  public func spawn(_ operation: @escaping @MainActor () async -> Void) -> Task<Void, Never> {
    spawnCount += 1
    let task = Task { await operation() }
    tasks.append(task)
    return task
  }

  /// Awaits every recorded task, including tasks recorded while it waits, until
  /// no un-awaited task is left. Each task is awaited once, so a finished task
  /// cannot make the loop spin.
  public func waitUntilIdle() async {
    while awaitedCount < tasks.count {
      let task = tasks[awaitedCount]
      await task.value
      awaitedCount += 1
    }
  }
}

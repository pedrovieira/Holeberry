import Foundation
import HoleberryCore

/// Configurable mock implementing `GravityUpdating` with stub injection and
/// call-count tracking.
@MainActor
public final class MockGravityUpdater: GravityUpdating {
  public var isUpdating = false
  public var completedAt: [UUID: Date] = [:]

  public var applyUpdateResult: [UUID: GravityUpdateOutcome] = [:]
  public private(set) var applyUpdateCallCount = 0
  /// One-shot: the next `applyUpdate()` awaits this before returning.
  public var applyUpdateGate: (@MainActor () async -> Void)?

  public private(set) var prunedServerIDs: Set<UUID>?

  public init() {}

  public func applyUpdate() async -> [UUID: GravityUpdateOutcome] {
    applyUpdateCallCount += 1
    if let gate = applyUpdateGate {
      applyUpdateGate = nil
      await gate()
    }
    return applyUpdateResult
  }

  public func prune(keeping serverIDs: Set<UUID>) {
    prunedServerIDs = serverIDs
  }
}

import Foundation
import HoleberryCore

/// Configurable mock implementing `GravityUpdating` with stub injection and
/// call-count tracking.
@MainActor
public final class MockGravityUpdater: GravityUpdating {
  public var isUpdating = false
  public var updatingServerIDs: Set<UUID> = []
  public var completedAt: [UUID: Date] = [:]

  public var updateAndWaitResult: [UUID: GravityUpdateOutcome] = [:]
  public private(set) var updateAndWaitCallCount = 0
  /// One-shot: the next `updateAndWait(scope:)` awaits this before returning.
  public var updateAndWaitGate: (@MainActor () async -> Void)?

  public var startUpdateIfIdleStub: GravityUpdateStart?
  public private(set) var startUpdateIfIdleLastScope: ServerScope?

  public private(set) var prunedServerIDs: Set<UUID>?

  public init() {}

  public func startUpdateIfIdle(scope: ServerScope) -> GravityUpdateStart {
    startUpdateIfIdleLastScope = scope
    if let startUpdateIfIdleStub { return startUpdateIfIdleStub }
    let result = updateAndWaitResult
    return .started(Task<[UUID: GravityUpdateOutcome], Never> { result })
  }

  public func updateAndWait(scope: ServerScope) async -> [UUID: GravityUpdateOutcome] {
    updateAndWaitCallCount += 1
    if let gate = updateAndWaitGate {
      updateAndWaitGate = nil
      await gate()
    }
    return updateAndWaitResult
  }

  public func prune(keeping serverIDs: Set<UUID>) {
    prunedServerIDs = serverIDs
  }
}

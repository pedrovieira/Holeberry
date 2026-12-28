import Foundation
import HoleberryCore

/// Configurable mock implementing `GravityUpdating` with stub injection and
/// call-count tracking.
@MainActor
public final class MockGravityUpdater: GravityUpdating {
  public var isUpdating = false
  public var updatingServerIDs: Set<UUID> = []
  public var completedAt: [UUID: Date] = [:]

  public var applyUpdateResult: [UUID: GravityUpdateOutcome] = [:]
  public private(set) var applyUpdateCallCount = 0
  /// One-shot: the next `applyUpdate(scope:)` awaits this before returning.
  public var applyUpdateGate: (@MainActor () async -> Void)?

  public var beginUpdateStub: GravityUpdateStart?
  public private(set) var beginUpdateLastScope: ServerScope?

  public private(set) var prunedServerIDs: Set<UUID>?

  public init() {}

  public func beginUpdate(scope: ServerScope) -> GravityUpdateStart {
    beginUpdateLastScope = scope
    if let beginUpdateStub { return beginUpdateStub }
    let result = applyUpdateResult
    return .started(Task<[UUID: GravityUpdateOutcome], Never> { result })
  }

  public func applyUpdate(scope: ServerScope) async -> [UUID: GravityUpdateOutcome] {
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

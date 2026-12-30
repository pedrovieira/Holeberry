import Foundation
import HoleberryCore

/// Configurable mock implementing `BlockingControlling` with stub injection
/// and call tracking.
@MainActor
public final class MockBlockingControlling: BlockingControlling {
  public var applyBlockingChangeStub: [UUID: Bool] = [:]
  public var applyBlockingChangeHandler: ((Bool, TimeInterval?, ServerScope) async -> [UUID: Bool])?
  public private(set) var applyBlockingChangeCallCount = 0
  public private(set) var applyBlockingChangeLastEnabled: Bool?
  public private(set) var applyBlockingChangeLastDuration: TimeInterval?
  public private(set) var applyBlockingChangeLastScope: ServerScope?

  public var startGravityUpdateIfIdleStub: GravityUpdateStart?
  public private(set) var startGravityUpdateIfIdleCallCount = 0
  public private(set) var startGravityUpdateIfIdleLastScope: ServerScope?

  public init() {}

  public func applyBlockingChange(
    enabled: Bool,
    duration: TimeInterval?,
    scope: ServerScope
  ) async -> [UUID: Bool] {
    applyBlockingChangeCallCount += 1
    applyBlockingChangeLastEnabled = enabled
    applyBlockingChangeLastDuration = duration
    applyBlockingChangeLastScope = scope
    if let applyBlockingChangeHandler {
      return await applyBlockingChangeHandler(enabled, duration, scope)
    }
    return applyBlockingChangeStub
  }

  public func startGravityUpdateIfIdle(scope: ServerScope) -> GravityUpdateStart {
    startGravityUpdateIfIdleCallCount += 1
    startGravityUpdateIfIdleLastScope = scope
    if let startGravityUpdateIfIdleStub {
      return startGravityUpdateIfIdleStub
    }
    return .started(Task<[UUID: GravityUpdateOutcome], Never> { [:] })
  }
}

import Foundation

/// Blocking and Gravity controls Holeberry exposes to the `holeberry` command.
@MainActor
public protocol BlockingControlling: AnyObject {
  func applyBlockingChange(
    enabled: Bool,
    duration: TimeInterval?,
    scope: ServerScope
  ) async -> [UUID: Bool]
  func startGravityUpdateIfIdle(scope: ServerScope) -> GravityUpdateStart
}

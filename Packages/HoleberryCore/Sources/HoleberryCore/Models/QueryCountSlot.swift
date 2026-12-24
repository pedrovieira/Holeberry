import Foundation

/// Query counts of one time slot. `timestamp` is any moment inside the slot;
/// `duration` is the slot length the server uses.
public struct QueryCountSlot: Equatable, Sendable {
  public let timestamp: Date
  public let duration: TimeInterval
  public let totalQueries: Int
  public let totalBlocked: Int

  public init(
    timestamp: Date, duration: TimeInterval, totalQueries: Int, totalBlocked: Int
  ) {
    self.timestamp = timestamp
    self.duration = duration
    self.totalQueries = totalQueries
    self.totalBlocked = totalBlocked
  }
}

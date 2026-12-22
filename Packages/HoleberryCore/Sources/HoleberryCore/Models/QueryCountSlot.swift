import Foundation

/// Query counts of one 10-minute slot. `timestamp` is any moment inside the slot.
public struct QueryCountSlot: Equatable, Sendable {
  public static let duration: TimeInterval = 600
  public let timestamp: Date
  public let totalQueries: Int
  public let totalBlocked: Int

  public init(timestamp: Date, totalQueries: Int, totalBlocked: Int) {
    self.timestamp = timestamp
    self.totalQueries = totalQueries
    self.totalBlocked = totalBlocked
  }
}

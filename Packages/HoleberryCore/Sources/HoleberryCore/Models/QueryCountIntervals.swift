import Foundation

/// Query counts for rolling 90-minute intervals over 24 hours, oldest first.
public struct QueryCountIntervals: Equatable, Sendable {
  private static let windowDuration: TimeInterval = 86_400
  private static let intervalDuration: TimeInterval = 5_400
  public static let intervalCount = Int(windowDuration / intervalDuration)

  public struct Interval: Equatable, Sendable {
    public let totalQueries: Int
    public let totalBlocked: Int

    public init(totalQueries: Int, totalBlocked: Int) {
      self.totalQueries = totalQueries
      self.totalBlocked = totalBlocked
    }
  }

  public let intervals: [Interval]

  /// Pads missing oldest intervals with zero and keeps the newest `intervalCount`.
  public init(intervals: [Interval]) {
    let recent = intervals.suffix(Self.intervalCount)
    let zero = Interval(totalQueries: 0, totalBlocked: 0)
    self.intervals = Array(repeating: zero, count: Self.intervalCount - recent.count) + Array(recent)
  }

  /// Adds the slots of all servers. Returns nil when `histories` is empty or a sum overflows.
  public static func make(histories: [[QueryCountSlot]], endingAt date: Date) -> QueryCountIntervals? {
    guard !histories.isEmpty else { return nil }

    var intervals = Array(
      repeating: Interval(totalQueries: 0, totalBlocked: 0),
      count: Self.intervalCount
    )
    for history in histories {
      for slot in history {
        let age = slotStart(date, duration: slot.duration) - slotStart(slot.timestamp, duration: slot.duration)
        guard (0..<Self.windowDuration).contains(age) else { continue }

        let intervalIndex = Self.intervalCount - 1 - Int(age / Self.intervalDuration)
        let current = intervals[intervalIndex]
        let (totalQueries, queriesOverflowed) = current.totalQueries.addingReportingOverflow(
          slot.totalQueries
        )
        let (totalBlocked, blockedOverflowed) = current.totalBlocked.addingReportingOverflow(
          slot.totalBlocked
        )
        guard !queriesOverflowed, !blockedOverflowed else { return nil }
        intervals[intervalIndex] = Interval(totalQueries: totalQueries, totalBlocked: totalBlocked)
      }
    }
    return QueryCountIntervals(intervals: intervals)
  }

  private static func slotStart(_ date: Date, duration: TimeInterval) -> Double {
    floor(date.timeIntervalSince1970 / duration) * duration
  }
}

import Foundation

/// Query counts for rolling 90-minute intervals over 24 hours, oldest first.
public struct QueryCountIntervals: Equatable, Sendable {
  public struct Interval: Equatable, Sendable {
    public let totalQueries: Int
    public let totalBlocked: Int

    public init(totalQueries: Int, totalBlocked: Int) {
      self.totalQueries = totalQueries
      self.totalBlocked = totalBlocked
    }
  }

  public static let intervalCount = windowSlotCount / slotsPerInterval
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
    guard let endIndex = slotIndex(for: date) else { return nil }

    var intervals = Array(
      repeating: Interval(totalQueries: 0, totalBlocked: 0),
      count: Self.intervalCount
    )
    for history in histories {
      for slot in history {
        guard let index = slotIndex(for: slot.timestamp) else { continue }
        let (age, ageOverflowed) = endIndex.subtractingReportingOverflow(index)
        guard !ageOverflowed, (0..<Self.windowSlotCount).contains(age) else { continue }

        let intervalIndex = Self.intervalCount - 1 - age / Self.slotsPerInterval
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

  private static let slotsPerInterval = 9
  private static let windowSlotCount = 144

  private static func slotIndex(for timestamp: Date) -> Int? {
    Int(exactly: floor(timestamp.timeIntervalSince1970 / QueryCountSlot.duration))
  }
}

import Foundation

/// Query counts for rolling intervals over 24 hours, oldest first.
public struct QueryCountIntervals: Equatable, Sendable {
  public enum Resolution: Equatable, Sendable {
    case ninetyMinutes
    case hourly

    public var intervalDuration: TimeInterval {
      switch self {
      case .ninetyMinutes: return 5_400
      case .hourly: return 3_600
      }
    }

    public var intervalCount: Int {
      switch self {
      case .ninetyMinutes: return 16
      case .hourly: return 24
      }
    }
  }

  private static let windowDuration: TimeInterval = 86_400

  public struct Interval: Equatable, Sendable {
    public let totalQueries: Int
    public let totalBlocked: Int

    public init(totalQueries: Int, totalBlocked: Int) {
      self.totalQueries = totalQueries
      self.totalBlocked = totalBlocked
    }
  }

  public let intervals: [Interval]
  public let resolution: Resolution

  /// Pads missing oldest intervals with zero and keeps the newest intervals for the resolution.
  public init(intervals: [Interval], resolution: Resolution = .ninetyMinutes) {
    let count = resolution.intervalCount
    let recent = intervals.suffix(count)
    let zero = Interval(totalQueries: 0, totalBlocked: 0)
    self.intervals = Array(repeating: zero, count: count - recent.count) + Array(recent)
    self.resolution = resolution
  }

  /// Adds the slots of all servers. Returns nil when `histories` is empty or a sum overflows.
  public static func make(
    histories: [[QueryCountSlot]],
    endingAt date: Date,
    resolution: Resolution = .ninetyMinutes
  ) -> QueryCountIntervals? {
    guard !histories.isEmpty else { return nil }

    let intervalCount = resolution.intervalCount
    let intervalDuration = resolution.intervalDuration
    var intervals = Array(
      repeating: Interval(totalQueries: 0, totalBlocked: 0),
      count: intervalCount
    )
    for history in histories {
      for slot in history {
        let age = slotStart(date, duration: slot.duration) - slotStart(slot.timestamp, duration: slot.duration)
        guard (0..<Self.windowDuration).contains(age) else { continue }

        let intervalIndex = intervalCount - 1 - Int(age / intervalDuration)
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
    return QueryCountIntervals(intervals: intervals, resolution: resolution)
  }

  private static func slotStart(_ date: Date, duration: TimeInterval) -> Double {
    floor(date.timeIntervalSince1970 / duration) * duration
  }
}

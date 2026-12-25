import Foundation
import Testing

@testable import HoleberryCore

@Suite("QueryCountIntervals")
struct QueryCountIntervalsTests {
  private let end = Date(timeIntervalSince1970: 1_704_153_900)

  @Test("Slots group into rolling intervals")
  func slotsGroupIntoRollingIntervals() {
    let slots = (0...144).map { offset in
      QueryCountSlot(
        timestamp: end.addingTimeInterval(-600 * Double(offset)),
        duration: 600,
        totalQueries: 10,
        totalBlocked: 2
      )
    }

    let counts = QueryCountIntervals.make(histories: [slots], endingAt: end, resolution: .ninetyMinutes)

    #expect(counts?.intervals.count == 16)
    #expect(
      counts?.intervals.allSatisfy {
        $0 == QueryCountIntervals.Interval(totalQueries: 90, totalBlocked: 18)
      } == true
    )
  }

  @Test("The newest slot is in the last interval")
  func newestSlotIsInLastInterval() {
    let slot = QueryCountSlot(timestamp: end, duration: 600, totalQueries: 7, totalBlocked: 3)

    let counts = QueryCountIntervals.make(histories: [[slot]], endingAt: end, resolution: .ninetyMinutes)

    let zero = QueryCountIntervals.Interval(totalQueries: 0, totalBlocked: 0)
    #expect(counts?.intervals[15] == QueryCountIntervals.Interval(totalQueries: 7, totalBlocked: 3))
    #expect(counts?.intervals.prefix(15).allSatisfy { $0 == zero } == true)
  }

  @Test("An interval boundary splits slots into adjacent intervals")
  func intervalBoundary() {
    let slots = [8, 9].map { offset in
      QueryCountSlot(
        timestamp: end.addingTimeInterval(-600 * Double(offset)),
        duration: 600,
        totalQueries: 1,
        totalBlocked: 0
      )
    }

    let counts = QueryCountIntervals.make(histories: [slots], endingAt: end, resolution: .ninetyMinutes)

    #expect(counts?.intervals[15].totalQueries == 1)
    #expect(counts?.intervals[14].totalQueries == 1)
  }

  @Test("Servers add by slot")
  func serversAddBySlot() {
    let first = [QueryCountSlot(timestamp: end, duration: 600, totalQueries: 7, totalBlocked: 3)]
    let second = [QueryCountSlot(timestamp: end, duration: 600, totalQueries: 5, totalBlocked: 1)]

    let counts = QueryCountIntervals.make(histories: [first, second], endingAt: end, resolution: .ninetyMinutes)

    #expect(counts?.intervals[15] == QueryCountIntervals.Interval(totalQueries: 12, totalBlocked: 4))
  }

  @Test("Slots outside the window are ignored")
  func slotsOutsideWindowAreIgnored() {
    let slots = [
      QueryCountSlot(timestamp: end.addingTimeInterval(600), duration: 600, totalQueries: 1, totalBlocked: 1),
      QueryCountSlot(
        timestamp: end.addingTimeInterval(-86_400 * 2), duration: 600, totalQueries: 1, totalBlocked: 1)
    ]

    let counts = QueryCountIntervals.make(histories: [slots], endingAt: end, resolution: .ninetyMinutes)

    let zero = QueryCountIntervals.Interval(totalQueries: 0, totalBlocked: 0)
    #expect(counts?.intervals.allSatisfy { $0 == zero } == true)
  }

  @Test("The window edge keeps offset 143 and ignores offset 144")
  func windowEdge() {
    let slots = [143, 144].map { offset in
      QueryCountSlot(
        timestamp: end.addingTimeInterval(-600 * Double(offset)),
        duration: 600,
        totalQueries: 1,
        totalBlocked: 0
      )
    }

    let counts = QueryCountIntervals.make(histories: [slots], endingAt: end, resolution: .ninetyMinutes)

    #expect(counts?.intervals[0].totalQueries == 1)
    #expect(counts?.intervals.reduce(0) { $0 + $1.totalQueries } == 1)
  }

  @Test("No histories returns nil")
  func noHistories() {
    #expect(QueryCountIntervals.make(histories: [], endingAt: end, resolution: .ninetyMinutes) == nil)

    let counts = QueryCountIntervals.make(histories: [[]], endingAt: end, resolution: .ninetyMinutes)

    let zero = QueryCountIntervals.Interval(totalQueries: 0, totalBlocked: 0)
    #expect(counts?.intervals.count == 16)
    #expect(counts?.intervals.allSatisfy { $0 == zero } == true)
  }

  @Test("Overflow returns nil")
  func overflowReturnsNil() {
    let slots = [
      QueryCountSlot(timestamp: end, duration: 600, totalQueries: Int.max, totalBlocked: 0),
      QueryCountSlot(timestamp: end, duration: 600, totalQueries: 1, totalBlocked: 0)
    ]

    #expect(QueryCountIntervals.make(histories: [slots], endingAt: end, resolution: .ninetyMinutes) == nil)
  }

  @Test("Init normalizes the interval count")
  func initNormalizesIntervalCount() {
    let single = QueryCountIntervals(
      intervals: [QueryCountIntervals.Interval(totalQueries: 5, totalBlocked: 1)],
      resolution: .ninetyMinutes
    )

    let zero = QueryCountIntervals.Interval(totalQueries: 0, totalBlocked: 0)
    #expect(single.intervals.count == 16)
    #expect(single.intervals.first == zero)
    #expect(single.intervals.last == QueryCountIntervals.Interval(totalQueries: 5, totalBlocked: 1))

    let many = (1...17).map { QueryCountIntervals.Interval(totalQueries: $0, totalBlocked: 0) }
    let normalized = QueryCountIntervals(intervals: many, resolution: .ninetyMinutes)

    #expect(normalized.intervals.count == 16)
    #expect(normalized.intervals.first?.totalQueries == 2)
    #expect(normalized.intervals.last?.totalQueries == 17)
  }

  @Test("Invalid timestamps are ignored")
  func invalidTimestampsAreIgnored() {
    let slots = [
      QueryCountSlot(
        timestamp: Date(timeIntervalSince1970: .infinity), duration: 600, totalQueries: 1, totalBlocked: 1),
      QueryCountSlot(timestamp: Date(timeIntervalSince1970: .nan), duration: 600, totalQueries: 1, totalBlocked: 1),
      QueryCountSlot(timestamp: Date(timeIntervalSince1970: 1e18), duration: 600, totalQueries: 1, totalBlocked: 1),
      QueryCountSlot(timestamp: end, duration: 600, totalQueries: 7, totalBlocked: 3)
    ]

    let counts = QueryCountIntervals.make(histories: [slots], endingAt: end, resolution: .ninetyMinutes)

    let zero = QueryCountIntervals.Interval(totalQueries: 0, totalBlocked: 0)
    #expect(counts?.intervals[15] == QueryCountIntervals.Interval(totalQueries: 7, totalBlocked: 3))
    #expect(counts?.intervals.prefix(15).allSatisfy { $0 == zero } == true)
  }

  @Test("Hourly slots are kept across the day")
  func hourlySlots() {
    let slots = (0..<24).map { offset in
      QueryCountSlot(
        timestamp: end.addingTimeInterval(-3_600 * Double(offset)),
        duration: 3_600,
        totalQueries: offset + 1,
        totalBlocked: 1
      )
    }

    let counts = QueryCountIntervals.make(histories: [slots], endingAt: end, resolution: .ninetyMinutes)

    let slotQueries = slots.reduce(0) { $0 + $1.totalQueries }
    let slotBlocked = slots.reduce(0) { $0 + $1.totalBlocked }
    #expect(counts?.intervals.reduce(0) { $0 + $1.totalQueries } == slotQueries)
    #expect(counts?.intervals.reduce(0) { $0 + $1.totalBlocked } == slotBlocked)
    #expect(counts?.intervals[15] == QueryCountIntervals.Interval(totalQueries: 3, totalBlocked: 2))
  }

  @Test("Mixed slot durations add up in the last interval")
  func mixedDurations() {
    let short = [QueryCountSlot(timestamp: end, duration: 600, totalQueries: 7, totalBlocked: 3)]
    let long = [QueryCountSlot(timestamp: end, duration: 3_600, totalQueries: 5, totalBlocked: 1)]

    let counts = QueryCountIntervals.make(histories: [short, long], endingAt: end, resolution: .ninetyMinutes)

    #expect(counts?.intervals[15] == QueryCountIntervals.Interval(totalQueries: 12, totalBlocked: 4))
  }

  @Test("Hourly resolution groups six ten-minute slots per interval")
  func hourlyResolutionGroupsSixSlotsPerInterval() {
    let slots = (0..<144).map { offset in
      QueryCountSlot(
        timestamp: end.addingTimeInterval(-600 * Double(offset)),
        duration: 600,
        totalQueries: 10,
        totalBlocked: 2
      )
    }

    let counts = QueryCountIntervals.make(
      histories: [slots],
      endingAt: end,
      resolution: .hourly
    )

    #expect(counts?.resolution == .hourly)
    #expect(counts?.intervals.count == 24)
    #expect(
      counts?.intervals.allSatisfy {
        $0 == QueryCountIntervals.Interval(totalQueries: 60, totalBlocked: 12)
      } == true
    )
  }

  @Test("Hourly interval boundary splits slots into adjacent intervals")
  func hourlyIntervalBoundary() {
    let slots = [5, 6].map { offset in
      QueryCountSlot(
        timestamp: end.addingTimeInterval(-600 * Double(offset)),
        duration: 600,
        totalQueries: 1,
        totalBlocked: 0
      )
    }

    let counts = QueryCountIntervals.make(
      histories: [slots],
      endingAt: end,
      resolution: .hourly
    )

    #expect(counts?.intervals[23].totalQueries == 1)
    #expect(counts?.intervals[22].totalQueries == 1)
  }

  @Test("Hourly init normalizes the interval count")
  func hourlyInitNormalizesIntervalCount() {
    let single = QueryCountIntervals(
      intervals: [QueryCountIntervals.Interval(totalQueries: 5, totalBlocked: 1)],
      resolution: .hourly
    )

    let zero = QueryCountIntervals.Interval(totalQueries: 0, totalBlocked: 0)
    #expect(single.resolution == .hourly)
    #expect(single.intervals.count == 24)
    #expect(single.intervals.first == zero)
    #expect(single.intervals.last == QueryCountIntervals.Interval(totalQueries: 5, totalBlocked: 1))

    let many = (1...25).map { QueryCountIntervals.Interval(totalQueries: $0, totalBlocked: 0) }
    let normalized = QueryCountIntervals(intervals: many, resolution: .hourly)

    #expect(normalized.intervals.count == 24)
    #expect(normalized.intervals.first?.totalQueries == 2)
    #expect(normalized.intervals.last?.totalQueries == 25)
  }
}

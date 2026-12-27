import Foundation
import HoleberryCore
import Testing

@Suite("QueryIntervalBar")
@MainActor
struct QueryIntervalBarTests {
  @Test func busiestIntervalFillsChart() {
    let intervals = [
      QueryCountIntervals.Interval(totalQueries: 40, totalBlocked: 10),
      QueryCountIntervals.Interval(totalQueries: 10, totalBlocked: 0),
      QueryCountIntervals.Interval(totalQueries: 100, totalBlocked: 20),
      QueryCountIntervals.Interval(totalQueries: 100, totalBlocked: 30)
    ]
    let bars = QueryIntervalBar.bars(
      for: QueryCountIntervals(intervals: intervals, resolution: .ninetyMinutes),
      chartHeight: 100,
      minimumHeight: 1
    )

    #expect(bars.count == 16)
    #expect(bars[12].totalHeight == 40)
    #expect(bars[12].blockedHeight == 10)
    #expect(bars[13].totalHeight == 10)
    #expect(bars[13].blockedHeight == 0)
    #expect(bars[14].totalHeight == 100)
    #expect(bars[14].blockedHeight == 20)
    #expect(bars[15].totalHeight == 100)
    #expect(bars[15].blockedHeight == 30)
  }

  @Test func peakComesFromIntervals() {
    let intervals = [
      QueryCountIntervals.Interval(totalQueries: 60, totalBlocked: 0),
      QueryCountIntervals.Interval(totalQueries: 60, totalBlocked: 0),
      QueryCountIntervals.Interval(totalQueries: 100, totalBlocked: 0),
      QueryCountIntervals.Interval(totalQueries: 0, totalBlocked: 0)
    ]
    let bars = QueryIntervalBar.bars(
      for: QueryCountIntervals(intervals: intervals, resolution: .ninetyMinutes),
      chartHeight: 120,
      minimumHeight: 1
    )

    #expect(bars.count == 16)
    #expect(bars[12].totalHeight == 72)
    #expect(bars[14].totalHeight == 120)
    #expect(bars[15].totalHeight == 1)
  }

  @Test func intervalsStayOldestFirst() {
    var intervals = Array(
      repeating: QueryCountIntervals.Interval(totalQueries: 0, totalBlocked: 0),
      count: QueryCountIntervals.Resolution.ninetyMinutes.intervalCount
    )
    intervals[0] = QueryCountIntervals.Interval(totalQueries: 100, totalBlocked: 10)
    intervals[15] = QueryCountIntervals.Interval(totalQueries: 10, totalBlocked: 1)

    let bars = QueryIntervalBar.bars(
      for: QueryCountIntervals(intervals: intervals, resolution: .ninetyMinutes),
      chartHeight: 100,
      minimumHeight: 1
    )

    #expect(bars[0].totalHeight == 100)
    #expect(bars[0].blockedHeight == 10)
    #expect(bars[15].totalHeight == 10)
    #expect(bars[15].blockedHeight == 1)
  }

  @Test func smallValuesStayVisible() {
    let intervals = [
      QueryCountIntervals.Interval(totalQueries: 1, totalBlocked: 1),
      QueryCountIntervals.Interval(totalQueries: 0, totalBlocked: 0),
      QueryCountIntervals.Interval(totalQueries: 100_000, totalBlocked: 0),
      QueryCountIntervals.Interval(totalQueries: 0, totalBlocked: 0)
    ]
    let bars = QueryIntervalBar.bars(
      for: QueryCountIntervals(intervals: intervals, resolution: .ninetyMinutes),
      chartHeight: 100,
      minimumHeight: 1
    )

    #expect(bars[12].totalHeight == 1)
    #expect(bars[12].blockedHeight == 1)
    #expect(bars[14].totalHeight == 100)
    #expect(bars[14].blockedHeight == 0)
  }

  @Test func noTraffic() {
    let bars = QueryIntervalBar.bars(
      for: QueryCountIntervals(intervals: [], resolution: .ninetyMinutes),
      chartHeight: 100,
      minimumHeight: 1
    )

    #expect(bars.count == 16)
    #expect(bars.allSatisfy { $0.totalHeight == 1 && $0.blockedHeight == 0 })
  }

  @Test func blockedNeverExceedsTotal() {
    let intervals = [QueryCountIntervals.Interval(totalQueries: 10, totalBlocked: 20)]
    let bars = QueryIntervalBar.bars(
      for: QueryCountIntervals(intervals: intervals, resolution: .ninetyMinutes),
      chartHeight: 100,
      minimumHeight: 1
    )

    #expect(bars[15].blockedHeight == bars[15].totalHeight)
  }

  @Test func hugeCountsDoNotOverflow() {
    let intervals = [
      QueryCountIntervals.Interval(totalQueries: Int.max, totalBlocked: Int.max),
      QueryCountIntervals.Interval(totalQueries: Int.max, totalBlocked: Int.max)
    ]
    let bars = QueryIntervalBar.bars(
      for: QueryCountIntervals(intervals: intervals, resolution: .ninetyMinutes),
      chartHeight: 100,
      minimumHeight: 1
    )

    #expect(bars.count == 16)
    #expect(bars[14].totalHeight == 100)
    #expect(bars[14].blockedHeight == 100)
    #expect(bars[15].totalHeight == 100)
    #expect(bars[15].blockedHeight == 100)
  }

  @Test func zeroOfABusyPeakHasMinimumLength() {
    let bar = QueryIntervalBar.bar(
      for: QueryCountIntervals.Interval(totalQueries: 0, totalBlocked: 0),
      peak: 100,
      chartHeight: 100,
      minimumHeight: 1
    )

    #expect(bar.totalHeight == 1)
    #expect(bar.blockedHeight == 0)
  }
}

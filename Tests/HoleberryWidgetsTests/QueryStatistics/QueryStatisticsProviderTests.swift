import Foundation
import HoleberryCore
import HoleberryCoreTestSupport
import Testing
import WidgetKit

@Suite("QueryStatisticsProvider")
@MainActor
struct QueryStatisticsProviderTests {
  @Test func chartResolutionPerFamily() {
    #expect(QueryStatisticsProvider.chartResolution(for: .systemSmall) == nil)
    #expect(QueryStatisticsProvider.chartResolution(for: .systemMedium) == .ninetyMinutes)
    #expect(QueryStatisticsProvider.chartResolution(for: .systemLarge) == .hourly)
  }

  @Test func timelineEntriesKeepQueryIntervals() {
    let checkedAt = Date(timeIntervalSince1970: 2_000)
    let now = checkedAt.addingTimeInterval(60)
    let server = ServerConfig(label: "Test", url: "https://test.local", version: .v6)
    let base = QueryStatisticsSnapshot(
      scope: .all,
      setupRequired: false,
      observations: ServerQueryObservation.make(
        servers: [server],
        results: [server.id: .success(QuerySummary(totalQueries: 10, totalBlocked: 2))],
        checkedAt: checkedAt
      )
    )
    let queryIntervals = QueryCountIntervals(
      intervals: [QueryCountIntervals.Interval(totalQueries: 10, totalBlocked: 2)],
      resolution: .ninetyMinutes
    )
    let entry = QueryStatisticsEntry(
      date: checkedAt,
      base: base,
      queryIntervals: queryIntervals
    )

    let timeline = QueryStatisticsProvider().makeTimeline(from: entry, now: now)

    #expect(entry.lastCheckedAt == checkedAt)
    #expect(timeline.entries.count > 1)
    #expect(timeline.entries.allSatisfy { $0.queryIntervals == queryIntervals })
    #expect(timeline.policy == .after(now.addingTimeInterval(15 * 60)))
  }
}

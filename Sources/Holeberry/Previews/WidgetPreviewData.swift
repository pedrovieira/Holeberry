import Foundation
import HoleberryCore
import WidgetKit

enum WidgetPreviewData {
  private static let livingRoomName = "Living room"

  private static let officeName = "Office"

  private static func resolution(for family: WidgetFamily) -> QueryCountIntervals.Resolution {
    family == .systemLarge ? .hourly : .ninetyMinutes
  }

  private static func sampleQueryIntervals(for family: WidgetFamily) -> QueryCountIntervals? {
    QueryStatisticsEntry.placeholder(family: family).queryIntervals
  }

  private static func zeroQueryIntervals(for family: WidgetFamily) -> QueryCountIntervals {
    QueryCountIntervals(intervals: [], resolution: resolution(for: family))
  }

  private static func aggregateServers() -> (livingRoom: ServerConfig, office: ServerConfig) {
    (
      ServerConfig(label: livingRoomName, url: "https://living.example", kind: .pihole(.v6)),
      ServerConfig(label: officeName, url: "https://office.example", kind: .pihole(.v6))
    )
  }

  static func unevenLoad(family: WidgetFamily) -> QueryStatisticsEntry {
    let servers = aggregateServers()
    return entry(
      now: .now,
      servers: [servers.livingRoom, servers.office],
      results: [
        servers.livingRoom.id: .success(QuerySummary(totalQueries: 171_300, totalBlocked: 29_400)),
        servers.office.id: .success(QuerySummary(totalQueries: 12_900, totalBlocked: 1_800))
      ],
      queryIntervals: sampleQueryIntervals(for: family)
    )
  }

  static func partial(family: WidgetFamily) -> QueryStatisticsEntry {
    let servers = aggregateServers()
    return entry(
      now: .now,
      servers: [servers.livingRoom, servers.office],
      results: [
        servers.livingRoom.id: .success(QuerySummary(totalQueries: 100, totalBlocked: 10)),
        servers.office.id: .failure(.network("preview"))
      ],
      queryIntervals: sampleQueryIntervals(for: family)
    )
  }

  static func allOffline() -> QueryStatisticsEntry {
    let servers = aggregateServers()
    return entry(
      now: .now,
      servers: [servers.livingRoom, servers.office],
      results: [
        servers.livingRoom.id: .failure(.network("preview")),
        servers.office.id: .failure(.network("preview"))
      ]
    )
  }

  static func noServers() -> QueryStatisticsEntry {
    QueryStatisticsEntry(
      date: .now,
      base: QueryStatisticsSnapshot(scope: .all, setupRequired: false, observations: [])
    )
  }

  static func zero(family: WidgetFamily) -> QueryStatisticsEntry {
    let servers = aggregateServers()
    return entry(
      now: .now,
      servers: [servers.livingRoom, servers.office],
      results: [
        servers.livingRoom.id: .success(QuerySummary(totalQueries: 0, totalBlocked: 0)),
        servers.office.id: .success(QuerySummary(totalQueries: 0, totalBlocked: 0))
      ],
      queryIntervals: zeroQueryIntervals(for: family)
    )
  }

  static func largeNumbers(family: WidgetFamily) -> QueryStatisticsEntry {
    let servers = aggregateServers()
    return entry(
      now: .now,
      servers: [servers.livingRoom, servers.office],
      results: [
        // Aggregate 99.97% shows as "100.0", the longest possible block rate text.
        servers.livingRoom.id: .success(QuerySummary(totalQueries: 500_000_000, totalBlocked: 500_000_000)),
        servers.office.id: .success(QuerySummary(totalQueries: 487_654_321, totalBlocked: 487_400_000))
      ],
      queryIntervals: sampleQueryIntervals(for: family)
    )
  }

  static func firstHalfEmpty(family: WidgetFamily) -> QueryStatisticsEntry {
    let intervals = firstHalfEmptyIntervals(for: family)
    let totalQueries = intervals.reduce(0) { $0 + $1.totalQueries }
    let totalBlocked = intervals.reduce(0) { $0 + $1.totalBlocked }
    let livingRoomQueries = 100_000
    let livingRoomBlocked = 15_000
    let servers = aggregateServers()
    return entry(
      now: .now,
      servers: [servers.livingRoom, servers.office],
      results: [
        servers.livingRoom.id: .success(
          QuerySummary(totalQueries: livingRoomQueries, totalBlocked: livingRoomBlocked)
        ),
        servers.office.id: .success(
          QuerySummary(
            totalQueries: totalQueries - livingRoomQueries,
            totalBlocked: totalBlocked - livingRoomBlocked
          )
        )
      ],
      queryIntervals: QueryCountIntervals(intervals: intervals, resolution: resolution(for: family))
    )
  }

  private static func firstHalfEmptyIntervals(for family: WidgetFamily) -> [QueryCountIntervals.Interval] {
    let empty = QueryCountIntervals.Interval(totalQueries: 0, totalBlocked: 0)
    let recentCounts: [(totalQueries: Int, totalBlocked: Int)]
    let emptyCount: Int
    if family == .systemLarge {
      emptyCount = 12
      recentCounts = [
        (6_000, 600), (6_000, 600), (4_500, 450), (4_500, 450),
        (8_000, 1_000), (8_000, 1_000), (10_500, 1_750), (10_500, 1_750),
        (18_000, 2_200), (25_000, 4_800), (22_000, 4_000), (14_000, 1_800)
      ]
    } else {
      emptyCount = 8
      recentCounts = [
        (12_000, 1_200), (9_000, 900), (16_000, 2_000), (21_000, 3_500),
        (18_000, 2_200), (25_000, 4_800), (22_000, 4_000), (14_000, 1_800)
      ]
    }
    let recent = recentCounts.map {
      QueryCountIntervals.Interval(totalQueries: $0.totalQueries, totalBlocked: $0.totalBlocked)
    }
    return Array(repeating: empty, count: emptyCount) + recent
  }

  static func stale(family: WidgetFamily) -> QueryStatisticsEntry {
    let now = Date.now
    let servers = aggregateServers()
    return entry(
      now: now,
      checkedAt: now.addingTimeInterval(-2 * 60 * 60),
      servers: [servers.livingRoom, servers.office],
      results: [
        servers.livingRoom.id: .success(QuerySummary(totalQueries: 30_000, totalBlocked: 3_000)),
        servers.office.id: .success(QuerySummary(totalQueries: 20_000, totalBlocked: 2_000))
      ],
      queryIntervals: sampleQueryIntervals(for: family)
    )
  }

  static func chartUnavailable() -> QueryStatisticsEntry {
    let servers = aggregateServers()
    return entry(
      now: .now,
      servers: [servers.livingRoom, servers.office],
      results: [
        servers.livingRoom.id: .success(QuerySummary(totalQueries: 121_600, totalBlocked: 20_900)),
        servers.office.id: .success(QuerySummary(totalQueries: 62_600, totalBlocked: 10_300))
      ]
    )
  }

  static func longServerNames(family: WidgetFamily) -> QueryStatisticsEntry {
    let livingRoom = ServerConfig(
      label: "Downstairs living room Pi-hole server with a very long name",
      url: "https://living.example",
      kind: .pihole(.v6)
    )
    let office = ServerConfig(
      label: "Upstairs office Pi-hole server with a very long name",
      url: "https://office.example",
      kind: .pihole(.v6)
    )
    return entry(
      now: .now,
      servers: [livingRoom, office],
      results: [
        livingRoom.id: .success(QuerySummary(totalQueries: 121_600, totalBlocked: 20_900)),
        office.id: .success(QuerySummary(totalQueries: 62_600, totalBlocked: 10_300))
      ],
      queryIntervals: sampleQueryIntervals(for: family)
    )
  }

  static func oneSavedServer(family: WidgetFamily) -> QueryStatisticsEntry {
    let server = ServerConfig(label: "Home Pi-hole", url: "https://pihole.example", kind: .pihole(.v6))
    return entry(
      now: .now,
      servers: [server],
      results: [server.id: .success(QuerySummary(totalQueries: 184_200, totalBlocked: 31_200))],
      queryIntervals: sampleQueryIntervals(for: family)
    )
  }

  static func individual(family: WidgetFamily) -> QueryStatisticsEntry {
    let server = ServerConfig(label: "Home Pi-hole", url: "https://pihole.example", kind: .pihole(.v6))
    return entry(
      now: .now,
      scope: .server(server.id),
      servers: [server],
      results: [server.id: .success(QuerySummary(totalQueries: 84_000, totalBlocked: 21_000))],
      queryIntervals: sampleQueryIntervals(for: family)
    )
  }

  static func individualLongName(family: WidgetFamily) -> QueryStatisticsEntry {
    let server = ServerConfig(
      label: "Downstairs living room Pi-hole",
      url: "https://pihole.example",
      kind: .pihole(.v6)
    )
    return entry(
      now: .now,
      scope: .server(server.id),
      servers: [server],
      results: [server.id: .success(QuerySummary(totalQueries: 84_000, totalBlocked: 21_000))],
      queryIntervals: sampleQueryIntervals(for: family)
    )
  }

  static func individualUnavailable() -> QueryStatisticsEntry {
    let server = ServerConfig(label: "Home Pi-hole", url: "https://pihole.example", kind: .pihole(.v6))
    return entry(
      now: .now,
      scope: .server(server.id),
      servers: [server],
      results: [server.id: .failure(.network("preview"))]
    )
  }

  static func removedServer() -> QueryStatisticsEntry {
    QueryStatisticsEntry(
      date: .now,
      base: QueryStatisticsSnapshot(scope: .server(UUID()), setupRequired: false, observations: [])
    )
  }

  static func editWidget() -> QueryStatisticsEntry {
    QueryStatisticsEntry(
      date: .now,
      base: QueryStatisticsSnapshot(scope: .noTarget, setupRequired: false, observations: [])
    )
  }

  private static func entry(
    now: Date,
    checkedAt: Date? = nil,
    scope: ServerScope = .all,
    servers: [ServerConfig],
    results: [UUID: Result<QuerySummary, ServerError>],
    queryIntervals: QueryCountIntervals? = nil
  ) -> QueryStatisticsEntry {
    QueryStatisticsEntry(
      date: now,
      base: QueryStatisticsSnapshot(
        scope: scope,
        setupRequired: false,
        observations: ServerQueryObservation.make(
          servers: servers,
          results: results,
          checkedAt: checkedAt ?? now
        )
      ),
      queryIntervals: queryIntervals
    )
  }
}

import Foundation
import HoleberryCore
import SwiftUI
import WidgetKit

// Xcode cannot host previews in a macOS widget extension: it launches the
// `widgetExtension` process type, which macOS does not support
// ("No plugin is registered to launch the process type widgetExtension").
// Keep the view compiled into the app target and preview it here instead.
// Previews use the macOS systemSmall and systemMedium widget sizes via
// `WidgetPreviewSize`.
#Preview("Small · All states") {
  WidgetPreviewGrid(family: .systemSmall)
}

#Preview("Medium · All states") {
  WidgetPreviewGrid(family: .systemMedium)
}

private struct WidgetPreviewTile: Identifiable, Sendable {
  let title: String
  let entry: QueryStatisticsEntry
  let colorScheme: ColorScheme?
  let mediumOnly: Bool

  var id: String { title }

  init(
    _ title: String,
    entry: QueryStatisticsEntry,
    colorScheme: ColorScheme? = nil,
    mediumOnly: Bool = false
  ) {
    self.title = title
    self.entry = entry
    self.colorScheme = colorScheme
    self.mediumOnly = mediumOnly
  }

  static let all: [WidgetPreviewTile] = [
    WidgetPreviewTile("Healthy · Light", entry: .placeholder(), colorScheme: .light),
    WidgetPreviewTile("Healthy · Dark", entry: .placeholder(), colorScheme: .dark),
    WidgetPreviewTile(
      "Chart unavailable",
      entry: WidgetPreviewData.chartUnavailable(),
      mediumOnly: true
    ),
    WidgetPreviewTile(
      "First half empty",
      entry: WidgetPreviewData.firstHalfEmpty(),
      mediumOnly: true
    ),
    WidgetPreviewTile("Partial", entry: WidgetPreviewData.partial()),
    WidgetPreviewTile("All offline", entry: WidgetPreviewData.allOffline()),
    WidgetPreviewTile("No servers", entry: WidgetPreviewData.noServers()),
    WidgetPreviewTile("Setup required", entry: .setupRequired()),
    WidgetPreviewTile("Edit widget", entry: WidgetPreviewData.editWidget()),
    WidgetPreviewTile("Zero", entry: WidgetPreviewData.zero()),
    WidgetPreviewTile("Large numbers", entry: WidgetPreviewData.largeNumbers()),
    WidgetPreviewTile("Stale", entry: WidgetPreviewData.stale()),
    WidgetPreviewTile("One server", entry: WidgetPreviewData.individual()),
    WidgetPreviewTile("One server · Long name", entry: WidgetPreviewData.individualLongName()),
    WidgetPreviewTile("One server · Unavailable", entry: WidgetPreviewData.individualUnavailable()),
    WidgetPreviewTile("One server · Server removed", entry: WidgetPreviewData.removedServer())
  ]
}

private struct WidgetPreviewGrid: View {
  let family: WidgetFamily

  private static let spacing: CGFloat = 24
  private static let padding: CGFloat = 24

  private var size: WidgetPreviewSize {
    family == .systemMedium ? .systemMedium : .systemSmall
  }

  private var columns: [GridItem] {
    let count = family == .systemMedium ? 3 : 4
    return Array(repeating: GridItem(.fixed(size.width), spacing: Self.spacing), count: count)
  }

  private var tiles: [WidgetPreviewTile] {
    WidgetPreviewTile.all.filter { family == .systemMedium || !$0.mediumOnly }
  }

  var body: some View {
    LazyVGrid(columns: columns, alignment: .leading, spacing: Self.spacing) {
      ForEach(tiles) { tile in
        WidgetPreviewTileView(tile: tile, family: family)
      }
    }
    .padding(Self.padding)
  }
}

private struct WidgetPreviewTileView: View {
  let tile: WidgetPreviewTile
  let family: WidgetFamily

  @Environment(\.colorScheme) private var colorScheme

  var body: some View {
    VStack(alignment: .leading, spacing: 6) {
      Text(tile.title)
        .font(.caption)
        .foregroundStyle(.secondary)
      WidgetPreviewTileSurface(tile: tile, family: family)
        .environment(\.colorScheme, tile.colorScheme ?? colorScheme)
    }
  }
}

private struct WidgetPreviewTileSurface: View {
  let tile: WidgetPreviewTile
  let family: WidgetFamily

  @Environment(\.colorScheme) private var colorScheme

  private var size: WidgetPreviewSize {
    family == .systemMedium ? .systemMedium : .systemSmall
  }

  var body: some View {
    ServerStatisticsGlanceWidgetEntryView(entry: tile.entry, family: family)
      .widgetPreviewFrame(size)
      .background(WidgetBrandColor.tileGradient(for: colorScheme))
      .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
  }
}

private enum WidgetPreviewData {
  private static let sampleQueryIntervals = QueryStatisticsEntry.placeholder().queryIntervals
  private static let zeroQueryIntervals = QueryCountIntervals(intervals: [])

  static func partial(now: Date = .now) -> QueryStatisticsEntry {
    let first = ServerConfig(id: UUID(), url: "https://first.example", version: .v6)
    let second = ServerConfig(id: UUID(), url: "https://second.example", version: .v6)
    return entry(
      now: now,
      servers: [first, second],
      results: [
        first.id: .success(QuerySummary(totalQueries: 100, totalBlocked: 10)),
        second.id: .failure(.network("preview"))
      ],
      queryIntervals: sampleQueryIntervals
    )
  }

  static func allOffline(now: Date = .now) -> QueryStatisticsEntry {
    let first = ServerConfig(id: UUID(), url: "https://first.example", version: .v6)
    let second = ServerConfig(id: UUID(), url: "https://second.example", version: .v6)
    return entry(
      now: now,
      servers: [first, second],
      results: [
        first.id: .failure(.network("preview")),
        second.id: .failure(.network("preview"))
      ]
    )
  }

  static func noServers(now: Date = .now) -> QueryStatisticsEntry {
    QueryStatisticsEntry(
      date: now,
      base: QueryStatisticsSnapshot(scope: .all, setupRequired: false, observations: [])
    )
  }

  static func zero(now: Date = .now) -> QueryStatisticsEntry {
    let server = ServerConfig(id: UUID(), url: "https://zero.example", version: .v6)
    return entry(
      now: now,
      servers: [server],
      results: [server.id: .success(QuerySummary(totalQueries: 0, totalBlocked: 0))],
      queryIntervals: zeroQueryIntervals
    )
  }

  static func largeNumbers(now: Date = .now) -> QueryStatisticsEntry {
    let server = ServerConfig(id: UUID(), url: "https://large.example", version: .v6)
    return entry(
      now: now,
      servers: [server],
      results: [
        // 99.97% shows as "100.0", the longest possible block rate text.
        server.id: .success(QuerySummary(totalQueries: 987_654_321, totalBlocked: 987_400_000))
      ],
      queryIntervals: sampleQueryIntervals
    )
  }

  static func firstHalfEmpty(now: Date = .now) -> QueryStatisticsEntry {
    let empty = QueryCountIntervals.Interval(totalQueries: 0, totalBlocked: 0)
    let recentCounts = [
      (totalQueries: 12_000, totalBlocked: 1_200),
      (totalQueries: 9_000, totalBlocked: 900),
      (totalQueries: 16_000, totalBlocked: 2_000),
      (totalQueries: 21_000, totalBlocked: 3_500),
      (totalQueries: 18_000, totalBlocked: 2_200),
      (totalQueries: 25_000, totalBlocked: 4_800),
      (totalQueries: 22_000, totalBlocked: 4_000),
      (totalQueries: 14_000, totalBlocked: 1_800)
    ]
    let recent = recentCounts.map {
      QueryCountIntervals.Interval(totalQueries: $0.totalQueries, totalBlocked: $0.totalBlocked)
    }
    let intervals = Array(repeating: empty, count: 8) + recent
    let totalQueries = intervals.reduce(0) { $0 + $1.totalQueries }
    let totalBlocked = intervals.reduce(0) { $0 + $1.totalBlocked }
    let server = ServerConfig(id: UUID(), url: "https://history.example", version: .v6)
    return entry(
      now: now,
      servers: [server],
      results: [
        server.id: .success(QuerySummary(totalQueries: totalQueries, totalBlocked: totalBlocked))
      ],
      queryIntervals: QueryCountIntervals(intervals: intervals)
    )
  }

  static func stale(now: Date = .now) -> QueryStatisticsEntry {
    let server = ServerConfig(id: UUID(), url: "https://stale.example", version: .v6)
    return entry(
      now: now,
      checkedAt: now.addingTimeInterval(-2 * 60 * 60),
      servers: [server],
      results: [server.id: .success(QuerySummary(totalQueries: 50_000, totalBlocked: 5_000))],
      queryIntervals: sampleQueryIntervals
    )
  }

  static func chartUnavailable(now: Date = .now) -> QueryStatisticsEntry {
    let server = ServerConfig(id: UUID(), url: "https://history.example", version: .v6)
    return entry(
      now: now,
      servers: [server],
      results: [server.id: .success(QuerySummary(totalQueries: 184_200, totalBlocked: 31_200))]
    )
  }

  static func individual(now: Date = .now) -> QueryStatisticsEntry {
    let server = ServerConfig(label: "Home Pi-hole", url: "https://pihole.example", version: .v6)
    return entry(
      now: now,
      scope: .server(server.id),
      servers: [server],
      results: [server.id: .success(QuerySummary(totalQueries: 84_000, totalBlocked: 21_000))],
      queryIntervals: sampleQueryIntervals
    )
  }

  static func individualLongName(now: Date = .now) -> QueryStatisticsEntry {
    let server = ServerConfig(
      label: "Downstairs living room Pi-hole",
      url: "https://pihole.example",
      version: .v6
    )
    return entry(
      now: now,
      scope: .server(server.id),
      servers: [server],
      results: [server.id: .success(QuerySummary(totalQueries: 84_000, totalBlocked: 21_000))],
      queryIntervals: sampleQueryIntervals
    )
  }

  static func individualUnavailable(now: Date = .now) -> QueryStatisticsEntry {
    let server = ServerConfig(label: "Home Pi-hole", url: "https://pihole.example", version: .v6)
    return entry(
      now: now,
      scope: .server(server.id),
      servers: [server],
      results: [server.id: .failure(.network("preview"))]
    )
  }

  static func removedServer(now: Date = .now) -> QueryStatisticsEntry {
    QueryStatisticsEntry(
      date: now,
      base: QueryStatisticsSnapshot(scope: .server(UUID()), setupRequired: false, observations: [])
    )
  }

  static func editWidget(now: Date = .now) -> QueryStatisticsEntry {
    QueryStatisticsEntry(
      date: now,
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

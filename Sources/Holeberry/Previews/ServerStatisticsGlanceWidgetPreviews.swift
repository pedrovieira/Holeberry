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
#Preview("Healthy") {
  ServerStatisticsGlanceWidgetEntryView(entry: .placeholder(), family: .systemSmall)
    .widgetPreviewFrame(.systemSmall)
}

#Preview("Healthy · Light") {
  ServerStatisticsGlanceWidgetEntryView(entry: .placeholder(), family: .systemSmall)
    .widgetPreviewFrame(.systemSmall)
    .preferredColorScheme(.light)
}

#Preview("Healthy · Dark") {
  ServerStatisticsGlanceWidgetEntryView(entry: .placeholder(), family: .systemSmall)
    .widgetPreviewFrame(.systemSmall)
    .preferredColorScheme(.dark)
}

#Preview("Partial") {
  ServerStatisticsGlanceWidgetEntryView(entry: WidgetPreviewData.partial(), family: .systemSmall)
    .widgetPreviewFrame(.systemSmall)
}

#Preview("All offline") {
  ServerStatisticsGlanceWidgetEntryView(entry: WidgetPreviewData.allOffline(), family: .systemSmall)
    .widgetPreviewFrame(.systemSmall)
}

#Preview("No servers") {
  ServerStatisticsGlanceWidgetEntryView(entry: WidgetPreviewData.noServers(), family: .systemSmall)
    .widgetPreviewFrame(.systemSmall)
}

#Preview("Setup required") {
  ServerStatisticsGlanceWidgetEntryView(entry: .setupRequired(), family: .systemSmall)
    .widgetPreviewFrame(.systemSmall)
}

#Preview("Zero") {
  ServerStatisticsGlanceWidgetEntryView(entry: WidgetPreviewData.zero(), family: .systemSmall)
    .widgetPreviewFrame(.systemSmall)
}

#Preview("Stale") {
  ServerStatisticsGlanceWidgetEntryView(entry: WidgetPreviewData.stale(), family: .systemSmall)
    .widgetPreviewFrame(.systemSmall)
}

#Preview("One server") {
  ServerStatisticsGlanceWidgetEntryView(entry: WidgetPreviewData.individual(), family: .systemSmall)
    .widgetPreviewFrame(.systemSmall)
}

#Preview("One server - Long name") {
  ServerStatisticsGlanceWidgetEntryView(entry: WidgetPreviewData.individualLongName(), family: .systemSmall)
    .widgetPreviewFrame(.systemSmall)
}

#Preview("One server - Unavailable") {
  ServerStatisticsGlanceWidgetEntryView(entry: WidgetPreviewData.individualUnavailable(), family: .systemSmall)
    .widgetPreviewFrame(.systemSmall)
}

#Preview("One server - Server removed") {
  ServerStatisticsGlanceWidgetEntryView(entry: WidgetPreviewData.removedServer(), family: .systemSmall)
    .widgetPreviewFrame(.systemSmall)
}

#Preview("Medium · Light") {
  ServerStatisticsGlanceWidgetEntryView(entry: .placeholder(), family: .systemMedium)
    .widgetPreviewFrame(.systemMedium)
    .preferredColorScheme(.light)
}

#Preview("Medium · Dark") {
  ServerStatisticsGlanceWidgetEntryView(entry: .placeholder(), family: .systemMedium)
    .widgetPreviewFrame(.systemMedium)
    .preferredColorScheme(.dark)
}

#Preview("Medium · Partial") {
  ServerStatisticsGlanceWidgetEntryView(entry: WidgetPreviewData.partial(), family: .systemMedium)
    .widgetPreviewFrame(.systemMedium)
}

#Preview("Medium · Chart unavailable") {
  ServerStatisticsGlanceWidgetEntryView(entry: WidgetPreviewData.chartUnavailable(), family: .systemMedium)
    .widgetPreviewFrame(.systemMedium)
}

#Preview("Medium · Zero") {
  ServerStatisticsGlanceWidgetEntryView(entry: WidgetPreviewData.zero(), family: .systemMedium)
    .widgetPreviewFrame(.systemMedium)
}

#Preview("Medium · Stale") {
  ServerStatisticsGlanceWidgetEntryView(entry: WidgetPreviewData.stale(), family: .systemMedium)
    .widgetPreviewFrame(.systemMedium)
}

#Preview("Medium · One server - Long name") {
  ServerStatisticsGlanceWidgetEntryView(entry: WidgetPreviewData.individualLongName(), family: .systemMedium)
    .widgetPreviewFrame(.systemMedium)
}

#Preview("Medium · All offline") {
  ServerStatisticsGlanceWidgetEntryView(entry: WidgetPreviewData.allOffline(), family: .systemMedium)
    .widgetPreviewFrame(.systemMedium)
}

#Preview("Medium · No servers") {
  ServerStatisticsGlanceWidgetEntryView(entry: WidgetPreviewData.noServers(), family: .systemMedium)
    .widgetPreviewFrame(.systemMedium)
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

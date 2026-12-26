import Foundation
import HoleberryCore
import WidgetKit

/// Fetches live query summaries for the widget's configured scope.
///
/// The configuration supplies `.all` or one saved server UUID. Every loading,
/// placeholder, and timeline path uses that scope, so a widget instance never
/// renders another instance's selection.
struct QueryStatisticsProvider: AppIntentTimelineProvider {
  typealias Intent = ServerStatisticsConfigurationIntent
  typealias Entry = QueryStatisticsEntry

  func placeholder(in context: Context) -> QueryStatisticsEntry {
    .placeholder(family: context.family)
  }

  /// Resolves an absent configuration to the aggregate choice.
  static func selection(for configuration: Intent) -> ServerStatisticsServerEntity {
    configuration.server ?? .allServers
  }

  static func chartResolution(for family: WidgetFamily) -> QueryCountIntervals.Resolution? {
    switch family {
    case .systemMedium: return .ninetyMinutes
    case .systemLarge: return .hourly
    default: return nil
    }
  }

  func snapshot(for configuration: Intent, in context: Context) async -> QueryStatisticsEntry {
    let selection = Self.selection(for: configuration)
    if context.isPreview {
      return .preview(for: selection, family: context.family)
    }
    return await loadEntry(
      now: Date(),
      scope: selection.scope,
      resolution: Self.chartResolution(for: context.family)
    )
  }

  func timeline(for configuration: Intent, in context: Context) async -> Timeline<QueryStatisticsEntry> {
    let selection = Self.selection(for: configuration)
    let entry = await loadEntry(
      now: Date(),
      scope: selection.scope,
      resolution: Self.chartResolution(for: context.family)
    )
    return makeTimeline(from: entry, now: Date())
  }

  @MainActor
  private func loadEntry(
    now: Date,
    scope: ServerScope,
    resolution: QueryCountIntervals.Resolution?
  ) async -> QueryStatisticsEntry {
    let detail: QueryStatisticsDetail = resolution == nil ? .none : .history
    let outcome = await WidgetStatisticsLoader().load(scope: scope, detail: detail)
    switch outcome {
    case .setupRequired:
      return .setupRequired(now: now, scope: scope)
    case .noServers:
      return .empty(now: now, scope: scope)
    case .configurationChanged(let servers):
      return changedConfigurationEntry(servers: servers, scope: scope)
    case .completed(let servers, let batch):
      return completedEntry(
        servers: servers,
        results: batch.results,
        queryIntervals: resolution.flatMap { batch.queryIntervals(resolution: $0) },
        observedAt: batch.observedAt,
        scope: scope
      )
    }
  }

  @MainActor
  private func changedConfigurationEntry(servers: [ServerConfig], scope: ServerScope) -> QueryStatisticsEntry {
    QueryStatisticsEntry(
      date: Date(),
      base: QueryStatisticsSnapshot(
        scope: scope,
        setupRequired: false,
        // A configuration change invalidates the fetch, so no old result survives it.
        observations: ServerQueryObservation.make(servers: servers, results: [:], checkedAt: nil)
      )
    )
  }

  @MainActor
  private func completedEntry(
    servers: [ServerConfig],
    results: [UUID: Result<QuerySummary, ServerError>],
    queryIntervals: QueryCountIntervals?,
    observedAt: Date,
    scope: ServerScope
  ) -> QueryStatisticsEntry {
    QueryStatisticsEntry(
      date: observedAt,
      base: QueryStatisticsSnapshot(
        scope: scope,
        setupRequired: false,
        observations: ServerQueryObservation.make(
          servers: servers,
          results: results,
          checkedAt: observedAt
        )
      ),
      queryIntervals: queryIntervals
    )
  }

  /// Internal so tests can check the entries: a WidgetKit `Context` cannot be created in a test.
  func makeTimeline(
    from entry: QueryStatisticsEntry,
    now: Date
  ) -> Timeline<QueryStatisticsEntry> {
    let nextFetch = now.addingTimeInterval(15 * 60)
    // Entries that only advance the footer keep the batch snapshot, so the
    // counts and the footer's update age come from the same fetch.
    let currentEntry = QueryStatisticsEntry(
      date: now,
      base: entry.base,
      queryIntervals: entry.queryIntervals
    )
    let footerDates = WidgetFooter.entryDates(
      observedAt: entry.lastCheckedAt,
      now: now
    )
    let footerEntries = footerDates.map { date in
      QueryStatisticsEntry(date: date, base: entry.base, queryIntervals: entry.queryIntervals)
    }

    return Timeline(
      entries: [currentEntry] + footerEntries,
      policy: .after(nextFetch)
    )
  }
}

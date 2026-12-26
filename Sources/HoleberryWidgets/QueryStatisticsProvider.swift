import Foundation
import HoleberryCore
import OSLog
import WidgetKit

/// Fetches live query summaries for the widget's configured scope.
///
/// The configuration supplies `.all` or one saved server UUID. Every loading,
/// placeholder, and timeline path uses that scope, so a widget instance never
/// renders another instance's selection.
struct QueryStatisticsProvider: AppIntentTimelineProvider {
  typealias Intent = ServerStatisticsConfigurationIntent
  typealias Entry = QueryStatisticsEntry

  private static let logger = Logger(subsystem: Logger.appSubsystem, category: "Widget")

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
    let reader = SharedStorageReader()
    let connections: any ConnectionReading
    do {
      connections = try reader.openConnectionReader()
    } catch {
      return setupRequiredEntry(now: now, scope: scope, error: error)
    }
    let client = OnDemandQueryStatisticsClient(connections: connections)
    let batch = await client.fetchStatistics(scope: scope, detail: resolution == nil ? .none : .history)
    // observedAt is stamped inside the client before it closes the transports.
    logSummaryFailures(batch.results)
    logHistoryFailures(batch.histories)

    // Migration readiness can change during the fetch. Only the saved list is
    // reread, so revalidation never opens the shared credential store again.
    let current: [ServerConfig]
    do {
      current = scope.select(from: try reader.servers())
    } catch {
      return setupRequiredEntry(now: now, scope: scope, error: error, revalidating: true)
    }
    guard current.elementsEqual(batch.servers, by: { $0.hasSameConnection(as: $1) }) else {
      return changedConfigurationEntry(servers: current, scope: scope)
    }
    guard !current.isEmpty else {
      return .empty(now: now, scope: scope)
    }

    return completedEntry(
      servers: current,
      results: batch.results,
      queryIntervals: resolution.flatMap { batch.queryIntervals(resolution: $0) },
      observedAt: batch.observedAt,
      scope: scope
    )
  }

  /// Logs the cause and shows guidance. Never logs credentials, response
  /// bodies, server URLs, or server UUIDs.
  @MainActor
  private func setupRequiredEntry(
    now: Date,
    scope: ServerScope,
    error: any Error,
    revalidating: Bool = false
  ) -> QueryStatisticsEntry {
    let stage = revalidating ? "revalidation" : "setup"
    Self.logger.error(
      "Widget shared storage \(stage, privacy: .public) failed: \(error.localizedDescription, privacy: .public)"
    )
    return .setupRequired(now: now, scope: scope)
  }

  /// Logs the coarse failure categories.
  /// Never logs credentials, response bodies, server URLs, or server UUIDs.
  private func logSummaryFailures(_ results: [UUID: Result<QuerySummary, ServerError>]) {
    logFailures(results, message: "Summary fetch failed")
  }

  private func logHistoryFailures(_ results: [UUID: Result<[QueryCountSlot], ServerError>]) {
    logFailures(results, message: "History fetch failed")
  }

  private func logFailures<Value>(
    _ results: [UUID: Result<Value, ServerError>],
    message: String
  ) {
    let failures = results.values.compactMap { result -> ServerError? in
      guard case .failure(let error) = result else { return nil }
      return error
    }
    guard !failures.isEmpty else { return }

    let categories = Set(failures.map(Self.failureCategory)).sorted().joined(separator: ",")
    let failureMessage = "\(message): failures=\(failures.count) categories=\(categories)"
    Self.logger.error("\(failureMessage, privacy: .public)")
  }

  private static func failureCategory(_ error: ServerError) -> String {
    switch error {
    case .unauthorized, .invalidCredentials, .missingCredential:
      return "credential"
    case .server(let code, _):
      return "server-\(code)"
    case .network:
      return "network"
    case .tlsUntrusted:
      return "tls"
    case .decoding, .unexpectedResponse:
      return "decoding"
    case .totpRequired:
      return "totpRequired"
    case .rateLimited, .sessionLimitReached:
      return "rateLimited"
    case .reauthenticationFailed:
      return "reauthenticationFailed"
    case .invalidDomain, .invalidServerURL, .unknown, .unsupported:
      return "other"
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

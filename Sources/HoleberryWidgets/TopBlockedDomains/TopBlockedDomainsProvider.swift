import Foundation
import HoleberryCore
import WidgetKit

/// Fetches live top blocked domains for the widget's configured scope.
struct TopBlockedDomainsProvider: AppIntentTimelineProvider {
  typealias Intent = TopBlockedDomainsConfigurationIntent
  typealias Entry = TopBlockedDomainsEntry

  func placeholder(in context: Context) -> TopBlockedDomainsEntry {
    .placeholder(now: Date(), scope: .all, serverName: nil)
  }

  /// Resolves an absent configuration to the aggregate choice.
  static func selection(for configuration: Intent) -> ServerStatisticsServerEntity {
    configuration.server ?? .allServers
  }

  func snapshot(for configuration: Intent, in context: Context) async -> TopBlockedDomainsEntry {
    let selection = Self.selection(for: configuration)
    if context.isPreview {
      return Self.preview(for: selection, now: Date())
    }
    return await loadEntry(scope: selection.scope, now: Date())
  }

  func timeline(for configuration: Intent, in context: Context) async -> Timeline<TopBlockedDomainsEntry> {
    let selection = Self.selection(for: configuration)
    let entry = await loadEntry(scope: selection.scope, now: Date())
    return makeTimeline(from: entry, now: Date())
  }

  static func preview(
    for selection: ServerStatisticsServerEntity,
    now: Date = Date()
  ) -> TopBlockedDomainsEntry {
    switch selection.resolution {
    case .aggregate, .saved:
      return .placeholder(now: now, scope: selection.scope, serverName: selection.name)
    case .missing, .unreadable:
      return TopBlockedDomainsEntry(
        date: now,
        base: QueryStatisticsSnapshot(scope: selection.scope, setupRequired: false, observations: []),
        topBlocked: nil
      )
    case .unavailable:
      return TopBlockedDomainsEntry(
        date: now,
        base: QueryStatisticsSnapshot(scope: selection.scope, setupRequired: true, observations: []),
        topBlocked: nil
      )
    }
  }

  @MainActor
  private func loadEntry(scope: ServerScope, now: Date) async -> TopBlockedDomainsEntry {
    let outcome = await WidgetStatisticsLoader().load(
      scope: scope,
      detail: .topBlockedDomains(limit: TopBlockedDomains.fetchLimit)
    )
    return Self.entry(for: outcome, scope: scope, now: now)
  }

  static func entry(
    for outcome: WidgetStatisticsOutcome,
    scope: ServerScope,
    now: Date
  ) -> TopBlockedDomainsEntry {
    switch outcome {
    case .setupRequired:
      return TopBlockedDomainsEntry(
        date: now,
        base: QueryStatisticsSnapshot(scope: scope, setupRequired: true, observations: []),
        topBlocked: nil
      )
    case .noServers:
      return TopBlockedDomainsEntry(
        date: now,
        base: QueryStatisticsSnapshot(scope: scope, setupRequired: false, observations: []),
        topBlocked: nil
      )
    case .configurationChanged(let servers):
      return TopBlockedDomainsEntry(
        date: now,
        base: QueryStatisticsSnapshot(
          scope: scope,
          setupRequired: false,
          observations: ServerQueryObservation.make(servers: servers, results: [:], checkedAt: nil)
        ),
        topBlocked: nil
      )
    case .completed(let servers, let batch):
      return TopBlockedDomainsEntry(
        date: batch.observedAt,
        base: QueryStatisticsSnapshot(
          scope: scope,
          setupRequired: false,
          observations: ServerQueryObservation.make(
            servers: servers,
            results: batch.topBlockedResults,
            checkedAt: batch.observedAt
          )
        ),
        topBlocked: batch.combinedTopBlockedDomains
      )
    }
  }

  /// Internal so tests can check the entries: a WidgetKit `Context` cannot be created in a test.
  func makeTimeline(
    from entry: TopBlockedDomainsEntry,
    now: Date
  ) -> Timeline<TopBlockedDomainsEntry> {
    let nextFetch = now.addingTimeInterval(15 * 60)
    let currentEntry = TopBlockedDomainsEntry(
      date: now,
      base: entry.base,
      topBlocked: entry.topBlocked
    )
    let footerDates = WidgetFooter.entryDates(
      observedAt: entry.status.lastCheckedAt,
      now: now
    )
    let footerEntries = footerDates.map { date in
      TopBlockedDomainsEntry(date: date, base: entry.base, topBlocked: entry.topBlocked)
    }

    return Timeline(
      entries: [currentEntry] + footerEntries,
      policy: .after(nextFetch)
    )
  }
}

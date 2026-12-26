import Foundation
import HoleberryCore
import SwiftUI
import WidgetKit

// Xcode cannot host previews in a macOS widget extension: it launches the
// `widgetExtension` process type, which macOS does not support
// ("No plugin is registered to launch the process type widgetExtension").
// Keep the view compiled into the app target and preview it here instead.
// Previews use the macOS systemMedium and systemLarge widget sizes via
// `WidgetPreviewSize`.

#Preview("Top blocked domains · Medium · All states") {
  TopBlockedDomainsPreviewGrid(family: .systemMedium)
}

#Preview("Top blocked domains · Large · All states") {
  TopBlockedDomainsPreviewGrid(family: .systemLarge)
}

enum TopBlockedDomainsPreviewState: String, CaseIterable, Identifiable, Sendable {
  case healthy
  case oneServerHidden = "one-server-hidden"
  case oneServerUnavailable = "one-server-unavailable"
  case allOffline = "all-offline"
  case threeDomains = "three-domains"
  case oneDomain = "one-domain"
  case nothingBlocked = "nothing-blocked"
  case domainsHidden = "domains-hidden"
  case largeCounts = "large-counts"
  case stale
  case serverRemoved = "server-removed"
  case setupRequired = "setup-required"
  case editWidget = "edit-widget"
  case noServers = "no-servers"

  var id: String { rawValue }

  func entry(now: Date) -> TopBlockedDomainsEntry {
    let checkedAt = now.addingTimeInterval(-5 * 60)
    switch self {
    case .healthy, .oneServerHidden, .oneServerUnavailable, .allOffline, .stale:
      return aggregateEntry(now: now, checkedAt: checkedAt)
    case .threeDomains, .oneDomain, .nothingBlocked, .domainsHidden, .largeCounts:
      return singleServerEntry(now: now, checkedAt: checkedAt)
    case .serverRemoved, .setupRequired, .editWidget, .noServers:
      return guidanceEntry(now: now)
    }
  }

  private func aggregateEntry(now: Date, checkedAt: Date) -> TopBlockedDomainsEntry {
    switch self {
    case .healthy:
      return Self.entry(
        now: now,
        checkedAt: checkedAt,
        servers: [Self.livingRoom],
        results: [Self.livingRoom.id: .success(QuerySummary(totalQueries: 184_200, totalBlocked: 31_200))],
        topBlocked: TopBlockedDomains(state: .list, totalBlocked: 31_200, domains: Self.sampleDomains)
      )
    case .oneServerHidden:
      return Self.entry(
        now: now,
        checkedAt: checkedAt,
        servers: [Self.livingRoom, Self.office],
        results: [
          Self.livingRoom.id: .success(QuerySummary(totalQueries: 121_600, totalBlocked: 20_900)),
          Self.office.id: .success(QuerySummary(totalQueries: 62_600, totalBlocked: 10_300))
        ],
        topBlocked: TopBlockedDomains(
          state: .list,
          totalBlocked: 20_900,
          domains: Self.sampleDomains,
          hiddenServerCount: 1
        )
      )
    case .oneServerUnavailable:
      return Self.entry(
        now: now,
        checkedAt: checkedAt,
        servers: [Self.livingRoom, Self.office],
        results: [
          Self.livingRoom.id: .success(QuerySummary(totalQueries: 121_600, totalBlocked: 20_900)),
          Self.office.id: .failure(.network("preview"))
        ],
        topBlocked: TopBlockedDomains(state: .list, totalBlocked: 20_900, domains: Self.sampleDomains)
      )
    case .allOffline:
      return Self.entry(
        now: now,
        checkedAt: checkedAt,
        servers: [Self.livingRoom, Self.office],
        results: [
          Self.livingRoom.id: .failure(.network("preview")),
          Self.office.id: .failure(.network("preview"))
        ],
        topBlocked: nil
      )
    default:
      return Self.entry(
        now: now,
        checkedAt: now.addingTimeInterval(-2 * 60 * 60),
        servers: [Self.livingRoom],
        results: [Self.livingRoom.id: .success(QuerySummary(totalQueries: 184_200, totalBlocked: 31_200))],
        topBlocked: TopBlockedDomains(state: .list, totalBlocked: 31_200, domains: Self.sampleDomains)
      )
    }
  }

  private func singleServerEntry(now: Date, checkedAt: Date) -> TopBlockedDomainsEntry {
    switch self {
    case .threeDomains:
      return Self.entry(
        now: now,
        checkedAt: checkedAt,
        scope: .server(Self.livingRoom.id),
        servers: [Self.livingRoom],
        results: [Self.livingRoom.id: .success(QuerySummary(totalQueries: 420, totalBlocked: 124))],
        topBlocked: TopBlockedDomains(
          state: .list,
          totalBlocked: 124,
          domains: [
            BlockedDomainCount(domain: "ads.example.com", count: 84),
            BlockedDomainCount(domain: "app-metrics.example.net", count: 31),
            BlockedDomainCount(domain: "graph.example.org", count: 9)
          ]
        )
      )
    case .oneDomain:
      return Self.entry(
        now: now,
        checkedAt: checkedAt,
        servers: [Self.livingRoom],
        results: [Self.livingRoom.id: .success(QuerySummary(totalQueries: 20, totalBlocked: 5))],
        topBlocked: TopBlockedDomains(
          state: .list,
          totalBlocked: 5,
          domains: [BlockedDomainCount(domain: "ads.example.com", count: 5)]
        )
      )
    case .nothingBlocked:
      return Self.entry(
        now: now,
        checkedAt: checkedAt,
        servers: [Self.livingRoom],
        results: [Self.livingRoom.id: .success(QuerySummary(totalQueries: 40, totalBlocked: 0))],
        topBlocked: TopBlockedDomains(state: .nothingBlocked, totalBlocked: 0, domains: [])
      )
    case .domainsHidden:
      return Self.entry(
        now: now,
        checkedAt: checkedAt,
        servers: [Self.livingRoom],
        results: [Self.livingRoom.id: .success(QuerySummary(totalQueries: 121_600, totalBlocked: 20_900))],
        topBlocked: TopBlockedDomains(state: .hidden, totalBlocked: 0, domains: [], hiddenServerCount: 1)
      )
    default:
      return Self.entry(
        now: now,
        checkedAt: checkedAt,
        servers: [Self.livingRoom],
        results: [Self.livingRoom.id: .success(QuerySummary(totalQueries: 90_000_000, totalBlocked: 15_000_000))],
        topBlocked: TopBlockedDomains(state: .list, totalBlocked: 15_000_000, domains: Self.largeCountDomains)
      )
    }
  }

  private func guidanceEntry(now: Date) -> TopBlockedDomainsEntry {
    let snapshot: QueryStatisticsSnapshot
    switch self {
    case .serverRemoved:
      snapshot = QueryStatisticsSnapshot(scope: .server(UUID()), setupRequired: false, observations: [])
    case .setupRequired:
      snapshot = QueryStatisticsSnapshot(scope: .all, setupRequired: true, observations: [])
    case .editWidget:
      snapshot = QueryStatisticsSnapshot(scope: .noTarget, setupRequired: false, observations: [])
    default:
      snapshot = QueryStatisticsSnapshot(scope: .all, setupRequired: false, observations: [])
    }
    return TopBlockedDomainsEntry(date: now, base: snapshot, topBlocked: nil)
  }

  private static let livingRoom = ServerConfig(label: "Living room", url: "https://living.example", kind: .pihole(.v6))
  private static let office = ServerConfig(label: "Office", url: "https://office.example", kind: .pihole(.v6))

  private static let sampleDomains: [BlockedDomainCount] = [
    BlockedDomainCount(domain: "ads.example.com", count: 4_812),
    BlockedDomainCount(domain: "app-metrics.example.net", count: 3_640),
    BlockedDomainCount(domain: "mobile.events.telemetry.example.com", count: 2_904),
    BlockedDomainCount(domain: "graph.example.org", count: 2_116),
    BlockedDomainCount(domain: "incoming.telemetry.example.net", count: 1_730),
    BlockedDomainCount(domain: "metrics.example.org", count: 1_204),
    BlockedDomainCount(domain: "browser.crash-reports.example.com", count: 942),
    BlockedDomainCount(domain: "ssl.analytics.example.net", count: 781),
    BlockedDomainCount(domain: "logs.example.org", count: 612),
    BlockedDomainCount(domain: "device-metrics-eu.tracking.example.com", count: 484)
  ]

  private static let largeCountDomains: [BlockedDomainCount] = [
    BlockedDomainCount(domain: "ads.example.com", count: 12_300_000),
    BlockedDomainCount(domain: "app-metrics.example.net", count: 999_900),
    BlockedDomainCount(domain: "mobile.events.telemetry.example.com", count: 500_000),
    BlockedDomainCount(domain: "graph.example.org", count: 250_000),
    BlockedDomainCount(domain: "incoming.telemetry.example.net", count: 120_000),
    BlockedDomainCount(domain: "metrics.example.org", count: 60_000),
    BlockedDomainCount(domain: "browser.crash-reports.example.com", count: 30_000),
    BlockedDomainCount(domain: "ssl.analytics.example.net", count: 15_000),
    BlockedDomainCount(domain: "logs.example.org", count: 7_500),
    BlockedDomainCount(domain: "device-metrics-eu.tracking.example.com", count: 3_000)
  ]

  private static func entry(
    now: Date,
    checkedAt: Date,
    scope: ServerScope = .all,
    servers: [ServerConfig],
    results: [UUID: Result<QuerySummary, ServerError>],
    topBlocked: TopBlockedDomains?
  ) -> TopBlockedDomainsEntry {
    TopBlockedDomainsEntry(
      date: now,
      base: QueryStatisticsSnapshot(
        scope: scope,
        setupRequired: false,
        observations: ServerQueryObservation.make(
          servers: servers,
          results: results,
          checkedAt: checkedAt
        )
      ),
      topBlocked: topBlocked
    )
  }
}

private struct TopBlockedDomainsPreviewTile: Identifiable, Sendable {
  let title: String
  let state: TopBlockedDomainsPreviewState
  let colorScheme: ColorScheme?

  var id: String { title }

  static let all: [TopBlockedDomainsPreviewTile] = [
    TopBlockedDomainsPreviewTile(title: "Healthy · Light", state: .healthy, colorScheme: .light),
    TopBlockedDomainsPreviewTile(title: "Healthy · Dark", state: .healthy, colorScheme: .dark),
    TopBlockedDomainsPreviewTile(title: "One server hidden", state: .oneServerHidden, colorScheme: nil),
    TopBlockedDomainsPreviewTile(title: "One server unavailable", state: .oneServerUnavailable, colorScheme: nil),
    TopBlockedDomainsPreviewTile(title: "All offline", state: .allOffline, colorScheme: nil),
    TopBlockedDomainsPreviewTile(title: "One server · 3 domains", state: .threeDomains, colorScheme: nil),
    TopBlockedDomainsPreviewTile(title: "One domain", state: .oneDomain, colorScheme: nil),
    TopBlockedDomainsPreviewTile(title: "Nothing blocked", state: .nothingBlocked, colorScheme: nil),
    TopBlockedDomainsPreviewTile(title: "Domains hidden", state: .domainsHidden, colorScheme: nil),
    TopBlockedDomainsPreviewTile(title: "Large counts", state: .largeCounts, colorScheme: nil),
    TopBlockedDomainsPreviewTile(title: "Stale", state: .stale, colorScheme: nil),
    TopBlockedDomainsPreviewTile(title: "Server removed", state: .serverRemoved, colorScheme: nil),
    TopBlockedDomainsPreviewTile(title: "Setup required", state: .setupRequired, colorScheme: nil),
    TopBlockedDomainsPreviewTile(title: "Edit widget", state: .editWidget, colorScheme: nil),
    TopBlockedDomainsPreviewTile(title: "No servers", state: .noServers, colorScheme: nil)
  ]
}

private struct TopBlockedDomainsPreviewGrid: View {
  let family: WidgetFamily

  private static let spacing: CGFloat = 24
  private static let padding: CGFloat = 24
  private static let now = Date(timeIntervalSince1970: 2_000_000)

  private var size: WidgetPreviewSize {
    family == .systemMedium ? .systemMedium : .systemLarge
  }

  private var columns: [GridItem] {
    let count = family == .systemMedium ? 3 : 4
    return Array(repeating: GridItem(.fixed(size.width), spacing: Self.spacing), count: count)
  }

  var body: some View {
    LazyVGrid(columns: columns, alignment: .leading, spacing: Self.spacing) {
      ForEach(TopBlockedDomainsPreviewTile.all) { tile in
        TopBlockedDomainsPreviewTileView(tile: tile, family: family, now: Self.now)
      }
    }
    .padding(Self.padding)
  }
}

private struct TopBlockedDomainsPreviewTileView: View {
  let tile: TopBlockedDomainsPreviewTile
  let family: WidgetFamily
  let now: Date

  @Environment(\.colorScheme) private var colorScheme

  var body: some View {
    VStack(alignment: .leading, spacing: 6) {
      Text(tile.title)
        .font(.caption)
        .foregroundStyle(.secondary)
      TopBlockedDomainsPreviewTileSurface(tile: tile, family: family, now: now)
        .environment(\.colorScheme, tile.colorScheme ?? colorScheme)
    }
  }
}

private struct TopBlockedDomainsPreviewTileSurface: View {
  let tile: TopBlockedDomainsPreviewTile
  let family: WidgetFamily
  let now: Date

  @Environment(\.colorScheme) private var colorScheme

  private var size: WidgetPreviewSize {
    family == .systemMedium ? .systemMedium : .systemLarge
  }

  var body: some View {
    TopBlockedDomainsEntryView(entry: tile.state.entry(now: now), family: family)
      .widgetPreviewFrame(size)
      .background(WidgetBrandColor.tileGradient(for: colorScheme))
      .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
  }
}

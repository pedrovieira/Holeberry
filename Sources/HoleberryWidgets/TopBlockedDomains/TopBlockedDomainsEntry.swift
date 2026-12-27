import Foundation
import HoleberryCore
import WidgetKit

/// One scoped top blocked domains snapshot and its presentation at the timeline render date.
struct TopBlockedDomainsEntry: TimelineEntry, Sendable {
  enum Content: Equatable, Sendable {
    case guidance(WidgetScopeStatus.Guidance)
    case unavailable
    case domainsHidden
    case nothingBlocked
    case list
  }

  let date: Date
  let base: QueryStatisticsSnapshot
  let topBlocked: TopBlockedDomains?

  var status: WidgetScopeStatus {
    WidgetScopeStatus(snapshot: base, date: date)
  }

  var content: Content {
    if let guidance = status.guidance { return .guidance(guidance) }
    guard let topBlocked else { return .unavailable }
    switch topBlocked.state {
    case .hidden: return .domainsHidden
    case .nothingBlocked: return .nothingBlocked
    case .list: return .list
    }
  }

  var captionNote: String? {
    guard let count = topBlocked?.hiddenServerCount, count > 0 else { return nil }
    return count == 1 ? "1 server hidden" : "\(count) servers hidden"
  }

  func domains(for family: WidgetFamily) -> [BlockedDomainCount] {
    let limit = family == .systemLarge ? TopBlockedDomains.displayLimit : 5
    return Array((topBlocked?.domains ?? []).prefix(limit))
  }

  var topShareLabel: String {
    "top \(domains(for: .systemLarge).count)"
  }

  var otherSharePercent: Int? {
    guard let topBlocked, topBlocked.otherBlocked > 0 else { return nil }
    return 100 - topBlocked.topSharePercent
  }

  func accessibilityText(for family: WidgetFamily) -> String {
    switch content {
    case .guidance(let guidance):
      return guidanceAccessibilityText(guidance)
    case .unavailable:
      return joinedAccessibility(status.accessibilityParts + ["Statistics unavailable"])
    case .domainsHidden:
      var parts = status.accessibilityParts
      parts.append("Domains hidden by Pi-hole settings")
      appendUpdateTime(to: &parts)
      return joinedAccessibility(parts)
    case .nothingBlocked:
      var parts = status.accessibilityParts
      parts.append("Nothing blocked in 24h")
      appendHiddenServerText(to: &parts)
      appendUpdateTime(to: &parts)
      return joinedAccessibility(parts)
    case .list:
      return listAccessibilityText(for: family)
    }
  }

  private func guidanceAccessibilityText(_ guidance: WidgetScopeStatus.Guidance) -> String {
    guard let detail = guidance.detail else { return guidance.title }
    return "\(guidance.title). \(detail)"
  }

  private func listAccessibilityText(for family: WidgetFamily) -> String {
    guard let topBlocked else { return "Statistics unavailable" }
    var parts = status.accessibilityParts
    parts.append("\(topBlocked.totalBlocked.formatted(.number)) blocked")
    let visibleDomains = domains(for: family)
    if family == .systemLarge {
      parts.append(
        "Top \(visibleDomains.count) domains: \(topBlocked.topSharePercent) percent of blocked queries")
    }
    for (index, domain) in visibleDomains.enumerated() {
      parts.append("\(index + 1): \(domain.domain), \(domain.count.formatted(.number)) blocked")
    }
    appendHiddenServerText(to: &parts)
    appendUpdateTime(to: &parts)
    return joinedAccessibility(parts)
  }

  private func appendHiddenServerText(to parts: inout [String]) {
    guard let hiddenServerCount = topBlocked?.hiddenServerCount, hiddenServerCount > 0 else { return }
    if hiddenServerCount == 1 {
      parts.append("1 server hides its domains")
    } else {
      parts.append("\(hiddenServerCount) servers hide their domains")
    }
  }

  private func appendUpdateTime(to parts: inout [String]) {
    if let lastCheckedAt = status.lastCheckedAt {
      parts.append(WidgetScopeStatus.updatedText(for: lastCheckedAt))
    }
  }

  private func joinedAccessibility(_ parts: [String]) -> String {
    parts.joined(separator: ". ")
  }

  static func placeholder(
    now: Date,
    scope: ServerScope,
    serverName: String?
  ) -> TopBlockedDomainsEntry {
    let server = ServerConfig(
      id: placeholderServerID(for: scope),
      label: serverName,
      url: "https://example.invalid",
      kind: .pihole(.v6)
    )
    let observations = ServerQueryObservation.make(
      servers: [server],
      results: [server.id: .success(QuerySummary(totalQueries: 184_200, totalBlocked: 31_200))],
      checkedAt: now
    )
    return TopBlockedDomainsEntry(
      date: now,
      base: QueryStatisticsSnapshot(
        scope: scope,
        setupRequired: false,
        observations: observations
      ),
      topBlocked: TopBlockedDomains(
        state: .list,
        totalBlocked: 31_200,
        domains: Self.placeholderDomains
      )
    )
  }

  private static func placeholderServerID(for scope: ServerScope) -> UUID {
    switch scope {
    case .all: return UUID()
    case .server(let id): return id
    case .noTarget: return UUID()
    }
  }

  private static let placeholderDomains: [BlockedDomainCount] = [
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
}

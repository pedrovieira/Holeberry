import Foundation
import HoleberryCore
import HoleberryCoreTestSupport
import Testing
import WidgetKit

@Suite("TopBlockedDomainsEntry")
@MainActor
struct TopBlockedDomainsEntryTests {
  private let checkedAt = Date(timeIntervalSince1970: 2_000)
  private let placeholderRows: [(String, Int)] = [
    ("ads.example.com", 4_812),
    ("app-metrics.example.net", 3_640),
    ("mobile.events.telemetry.example.com", 2_904),
    ("graph.example.org", 2_116),
    ("incoming.telemetry.example.net", 1_730),
    ("metrics.example.org", 1_204),
    ("browser.crash-reports.example.com", 942),
    ("ssl.analytics.example.net", 781),
    ("logs.example.org", 612),
    ("device-metrics-eu.tracking.example.com", 484)
  ]

  private struct GuidanceExpectation {
    let snapshot: QueryStatisticsSnapshot
    let guidance: WidgetScopeStatus.Guidance
    let text: String
  }

  @Test func contentMapsGuidanceStates() {
    let removedID = UUID()
    let states = [
      GuidanceExpectation(
        snapshot: QueryStatisticsSnapshot(scope: .all, setupRequired: true, observations: []),
        guidance: .setupRequired,
        text: "Open Holeberry to finish setup"
      ),
      GuidanceExpectation(
        snapshot: QueryStatisticsSnapshot(scope: .all, setupRequired: false, observations: []),
        guidance: .noServers,
        text: "Add a server in Holeberry"
      ),
      GuidanceExpectation(
        snapshot: QueryStatisticsSnapshot(scope: .server(removedID), setupRequired: false, observations: []),
        guidance: .serverRemoved,
        text: "Server removed. Edit widget to choose another server"
      ),
      GuidanceExpectation(
        snapshot: QueryStatisticsSnapshot(scope: .noTarget, setupRequired: true, observations: []),
        guidance: .editWidget,
        text: "Edit widget to choose a server"
      )
    ]
    let topBlocked = TopBlockedDomains(state: .list, totalBlocked: 5, domains: [domain("a.example.com", 5)])
    for state in states {
      let entry = TopBlockedDomainsEntry(date: checkedAt, base: state.snapshot, topBlocked: topBlocked)
      #expect(entry.content == .guidance(state.guidance))
      #expect(entry.accessibilityText(for: .systemMedium) == state.text)
    }
  }

  @Test func contentMapsUnavailableAndModelStates() {
    let server = makeServer()
    let base = snapshot(
      servers: [server],
      results: [server.id: .success(QuerySummary(totalQueries: 20, totalBlocked: 5))]
    )
    let unavailable = TopBlockedDomainsEntry(date: checkedAt, base: base, topBlocked: nil)
    let hidden = TopBlockedDomainsEntry(
      date: checkedAt,
      base: base,
      topBlocked: TopBlockedDomains(state: .hidden, totalBlocked: 0, domains: [], hiddenServerCount: 1)
    )
    let nothingBlocked = TopBlockedDomainsEntry(
      date: checkedAt,
      base: base,
      topBlocked: TopBlockedDomains(state: .nothingBlocked, totalBlocked: 0, domains: [])
    )
    let list = TopBlockedDomainsEntry(
      date: checkedAt,
      base: base,
      topBlocked: TopBlockedDomains(state: .list, totalBlocked: 5, domains: [domain("a.example.com", 5)])
    )

    #expect(unavailable.content == .unavailable)
    #expect(unavailable.accessibilityText(for: .systemMedium).contains("Statistics unavailable"))
    #expect(hidden.content == .domainsHidden)
    #expect(hidden.accessibilityText(for: .systemMedium).contains("Domains hidden by Pi-hole settings"))
    #expect(nothingBlocked.content == .nothingBlocked)
    #expect(nothingBlocked.accessibilityText(for: .systemMedium).contains("Nothing blocked in 24h"))
    #expect(list.content == .list)
  }

  @Test func hiddenAndNothingBlockedSpeakHeader() {
    let online = makeServer()
    let failed = ServerConfig(label: "Office", url: "https://office.example", version: .v6)
    let allOnline = snapshot(
      servers: [online],
      results: [online.id: .success(QuerySummary(totalQueries: 20, totalBlocked: 5))]
    )
    let partial = snapshot(
      servers: [online, failed],
      results: [
        online.id: .success(QuerySummary(totalQueries: 20, totalBlocked: 0)),
        failed.id: .failure(.network("preview"))
      ]
    )
    let hidden = TopBlockedDomainsEntry(
      date: checkedAt,
      base: allOnline,
      topBlocked: TopBlockedDomains(state: .hidden, totalBlocked: 0, domains: [], hiddenServerCount: 1)
    )
    let nothingBlocked = TopBlockedDomainsEntry(
      date: checkedAt,
      base: partial,
      topBlocked: TopBlockedDomains(state: .nothingBlocked, totalBlocked: 0, domains: [])
    )
    let nothingBlockedWithHidden = TopBlockedDomainsEntry(
      date: checkedAt,
      base: allOnline,
      topBlocked: TopBlockedDomains(state: .nothingBlocked, totalBlocked: 0, domains: [], hiddenServerCount: 1)
    )
    let updated = WidgetScopeStatus.updatedText(for: checkedAt)

    #expect(
      hidden.accessibilityText(for: .systemMedium)
        == "All servers online. 24 hours. Domains hidden by Pi-hole settings. \(updated)"
    )
    let nothingText = nothingBlocked.accessibilityText(for: .systemMedium)
    #expect(nothingText.hasPrefix("Some servers unavailable"))
    #expect(nothingText.contains("Nothing blocked in 24h"))
    #expect(nothingText.hasSuffix(updated))
    #expect(
      nothingBlockedWithHidden.accessibilityText(for: .systemMedium)
        == "All servers online. 24 hours. Nothing blocked in 24h. 1 server hides its domains. \(updated)"
    )
  }

  @Test func captionNoteCountsHiddenServers() {
    let server = makeServer()
    let base = snapshot(
      servers: [server],
      results: [server.id: .success(QuerySummary(totalQueries: 20, totalBlocked: 5))]
    )
    let zero = TopBlockedDomainsEntry(
      date: checkedAt,
      base: base,
      topBlocked: TopBlockedDomains(state: .list, totalBlocked: 5, domains: [domain("a.example.com", 5)])
    )
    let one = TopBlockedDomainsEntry(
      date: checkedAt,
      base: base,
      topBlocked: TopBlockedDomains(
        state: .list, totalBlocked: 5, domains: [domain("a.example.com", 5)], hiddenServerCount: 1)
    )
    let two = TopBlockedDomainsEntry(
      date: checkedAt,
      base: base,
      topBlocked: TopBlockedDomains(
        state: .list, totalBlocked: 5, domains: [domain("a.example.com", 5)], hiddenServerCount: 2)
    )

    #expect(zero.captionNote == nil)
    #expect(one.captionNote == "1 server hidden")
    #expect(two.captionNote == "2 servers hidden")
  }

  @Test func domainsForFamilyKeepsFiveOrTen() {
    let domains = (1...12).map { domain("d\($0).example.com", 13 - $0) }
    let entry = TopBlockedDomainsEntry(
      date: checkedAt,
      base: QueryStatisticsSnapshot(scope: .all, setupRequired: false, observations: []),
      topBlocked: TopBlockedDomains(state: .list, totalBlocked: 78, domains: domains)
    )

    #expect(entry.domains(for: .systemSmall).map(\.domain) == Array(domains.prefix(5)).map(\.domain))
    #expect(entry.domains(for: .systemMedium).map(\.domain) == Array(domains.prefix(5)).map(\.domain))
    #expect(entry.domains(for: .systemLarge).map(\.domain) == Array(domains.prefix(10)).map(\.domain))
  }

  @Test func topShareLabelUsesLargeDomains() {
    let base = QueryStatisticsSnapshot(scope: .all, setupRequired: false, observations: [])
    let placeholder = TopBlockedDomainsEntry.placeholder(now: checkedAt, scope: .all, serverName: nil)
    let three = TopBlockedDomainsEntry(
      date: checkedAt,
      base: base,
      topBlocked: TopBlockedDomains(
        state: .list,
        totalBlocked: 6,
        domains: [
          domain("a.example.com", 3),
          domain("b.example.com", 2),
          domain("c.example.com", 1)
        ])
    )
    let one = TopBlockedDomainsEntry(
      date: checkedAt,
      base: base,
      topBlocked: TopBlockedDomains(state: .list, totalBlocked: 1, domains: [domain("a.example.com", 1)])
    )

    #expect(placeholder.topShareLabel == "top 10")
    #expect(three.topShareLabel == "top 3")
    #expect(one.topShareLabel == "top 1")
  }

  @Test func otherSharePercent() {
    let placeholder = TopBlockedDomainsEntry.placeholder(now: checkedAt, scope: .all, serverName: nil)
    let full = TopBlockedDomainsEntry(
      date: checkedAt,
      base: QueryStatisticsSnapshot(scope: .all, setupRequired: false, observations: []),
      topBlocked: TopBlockedDomains(state: .list, totalBlocked: 5, domains: [domain("a.example.com", 5)])
    )

    #expect(placeholder.otherSharePercent == 38)
    #expect(full.otherSharePercent == nil)
  }

  @Test func staleEntryKeepsList() {
    let server = makeServer()
    let base = snapshot(
      servers: [server],
      results: [server.id: .success(QuerySummary(totalQueries: 20, totalBlocked: 5))]
    )
    let entry = TopBlockedDomainsEntry(
      date: checkedAt.addingTimeInterval(3_601),
      base: base,
      topBlocked: TopBlockedDomains(state: .list, totalBlocked: 5, domains: [domain("a.example.com", 5)])
    )

    #expect(entry.status.availability == .notChecked)
    #expect(entry.content == .list)
  }

  @Test func largePlaceholderAccessibilityText() {
    let entry = TopBlockedDomainsEntry.placeholder(now: checkedAt, scope: .all, serverName: nil)
    var rowTexts: [String] = []
    for (index, row) in placeholderRows.enumerated() {
      rowTexts.append("\(index + 1): \(row.0), \(row.1.formatted(.number)) blocked")
    }
    let rows = rowTexts.joined(separator: ". ")
    let expected = [
      "All servers online",
      "24 hours",
      "\(31_200.formatted(.number)) blocked",
      "Top 10 domains: 62 percent of blocked queries",
      rows
    ].joined(separator: ". ")

    let text = entry.accessibilityText(for: .systemLarge)
    #expect(text.hasPrefix(expected))
    #expect(text.hasSuffix(WidgetScopeStatus.updatedText(for: checkedAt)))
  }

  @Test func mediumPlaceholderAccessibilityTextHasNoSharePartAndFiveRows() {
    let entry = TopBlockedDomainsEntry.placeholder(now: checkedAt, scope: .all, serverName: nil)
    var rowTexts: [String] = []
    for (index, row) in placeholderRows.prefix(5).enumerated() {
      rowTexts.append("\(index + 1): \(row.0), \(row.1.formatted(.number)) blocked")
    }
    let rows = rowTexts.joined(separator: ". ")
    let expected = [
      "All servers online",
      "24 hours",
      "\(31_200.formatted(.number)) blocked",
      rows
    ].joined(separator: ". ")

    let text = entry.accessibilityText(for: .systemMedium)
    #expect(text.hasPrefix(expected))
    #expect(!text.contains("Top 10 domains"))
    #expect(!text.contains("6: metrics.example.org"))
    #expect(text.hasSuffix(WidgetScopeStatus.updatedText(for: checkedAt)))
  }

  @Test func accessibilityTextMentionsHiddenServers() {
    let server = makeServer()
    let base = snapshot(
      servers: [server],
      results: [server.id: .success(QuerySummary(totalQueries: 20, totalBlocked: 10))]
    )
    let one = TopBlockedDomainsEntry(
      date: checkedAt,
      base: base,
      topBlocked: TopBlockedDomains(
        state: .list, totalBlocked: 10, domains: [domain("a.example.com", 6)], hiddenServerCount: 1)
    )
    let two = TopBlockedDomainsEntry(
      date: checkedAt,
      base: base,
      topBlocked: TopBlockedDomains(
        state: .list, totalBlocked: 10, domains: [domain("a.example.com", 6)], hiddenServerCount: 2)
    )

    #expect(one.accessibilityText(for: .systemMedium).contains("1 server hides its domains"))
    #expect(two.accessibilityText(for: .systemMedium).contains("2 servers hide their domains"))
  }

  private func domain(_ name: String, _ count: Int) -> BlockedDomainCount {
    BlockedDomainCount(domain: name, count: count)
  }

  private func makeServer() -> ServerConfig {
    ServerConfig(label: "Home", url: "https://pihole.example", version: .v6)
  }

  private func snapshot(
    scope: ServerScope = .all,
    setupRequired: Bool = false,
    servers: [ServerConfig] = [],
    results: [UUID: Result<QuerySummary, ServerError>] = [:]
  ) -> QueryStatisticsSnapshot {
    QueryStatisticsSnapshot(
      scope: scope,
      setupRequired: setupRequired,
      observations: ServerQueryObservation.make(
        servers: servers,
        results: results,
        checkedAt: checkedAt
      )
    )
  }
}

import Foundation
import HoleberryCore
import HoleberryCoreTestSupport
import Testing
import WidgetKit

@Suite("TopBlockedDomainsProvider")
@MainActor
struct TopBlockedDomainsProviderTests {
  @Test func timelineKeepsTopBlocked() {
    let checkedAt = Date(timeIntervalSince1970: 2_000)
    let now = checkedAt.addingTimeInterval(60)
    let entry = TopBlockedDomainsEntry.placeholder(now: checkedAt, scope: .all, serverName: nil)

    let timeline = TopBlockedDomainsProvider().makeTimeline(from: entry, now: now)

    #expect(timeline.entries.count > 1)
    #expect(timeline.entries.allSatisfy { $0.topBlocked == entry.topBlocked })
    #expect(timeline.entries.allSatisfy { $0.base == entry.base })
    #expect(timeline.policy == .after(now.addingTimeInterval(15 * 60)))
  }

  @Test func configurationDefaultsToAllServers() {
    let intent = TopBlockedDomainsConfigurationIntent()

    #expect(intent.server?.id == "all")
  }

  @Test func clearedServerSelectionFallsBackToAllServers() {
    let intent = TopBlockedDomainsConfigurationIntent()
    intent.server = nil

    let selection = TopBlockedDomainsProvider.selection(for: intent)

    #expect(selection == .allServers)
  }

  @Test func previewForSavedServerShowsItsNameAndList() {
    let now = Date(timeIntervalSince1970: 2_000)
    let server = ServerConfig(label: "Living room", url: "https://pihole.example", version: .v6)
    let selection = ServerStatisticsServerEntity(
      id: server.id.uuidString,
      name: "Living room",
      detail: nil,
      resolution: .saved
    )

    let entry = TopBlockedDomainsProvider.preview(for: selection, now: now)

    #expect(entry.base.scope == .server(server.id))
    #expect(entry.status.selectedServerName == "Living room")
    #expect(entry.content == .list)
  }

  @Test func previewForMissingServerShowsServerRemoved() {
    let selection = ServerStatisticsServerEntity(
      id: UUID().uuidString,
      name: "Server removed",
      detail: nil,
      resolution: .missing
    )

    let entry = TopBlockedDomainsProvider.preview(for: selection, now: Date(timeIntervalSince1970: 2_000))

    #expect(entry.content == .guidance(.serverRemoved))
  }

  @Test func previewForUnavailableServerShowsSetupRequired() {
    let selection = ServerStatisticsServerEntity(
      id: UUID().uuidString,
      name: "Server",
      detail: nil,
      resolution: .unavailable
    )

    let entry = TopBlockedDomainsProvider.preview(for: selection, now: Date(timeIntervalSince1970: 2_000))

    #expect(entry.content == .guidance(.setupRequired))
  }

  @Test func previewForUnreadableSelectionAsksToEditWidget() {
    let selection = ServerStatisticsServerEntity(
      id: "not-a-uuid",
      name: "Server",
      detail: nil,
      resolution: .unreadable
    )

    let entry = TopBlockedDomainsProvider.preview(for: selection, now: Date(timeIntervalSince1970: 2_000))

    #expect(entry.content == .guidance(.editWidget))
  }

  @Test func completedEntryWithAllServersAvailableUsesBatchValues() {
    let first = ServerConfig(label: "First", url: "https://first.example", version: .v6)
    let second = ServerConfig(label: "Second", url: "https://second.example", version: .v6)
    let observedAt = Date(timeIntervalSince1970: 5_000)
    let now = observedAt.addingTimeInterval(600)
    let batch = QueryStatisticsBatch(
      servers: [first, second],
      results: [
        first.id: .success(QuerySummary(totalQueries: 30, totalBlocked: 12)),
        second.id: .success(QuerySummary(totalQueries: 20, totalBlocked: 8))
      ],
      topBlockedDomains: [
        first.id: .success([BlockedDomainCount(domain: "ads.example.com", count: 7)]),
        second.id: .success([BlockedDomainCount(domain: "tracker.example.com", count: 5)])
      ],
      observedAt: observedAt
    )
    let outcome = WidgetStatisticsOutcome.completed(servers: [first, second], batch: batch)

    let entry = TopBlockedDomainsProvider.entry(for: outcome, scope: .all, now: now)

    #expect(entry.date == observedAt)
    #expect(entry.status.lastCheckedAt == observedAt)
    #expect(entry.status.availability == .allAvailable)
    #expect(entry.topBlocked != nil)
    #expect(entry.topBlocked == batch.combinedTopBlockedDomains)
    #expect(entry.content == .list)
  }

  @Test func completedEntryExcludesFailedTopListFromAvailabilityAndCounts() {
    let working = ServerConfig(label: "Working", url: "https://working.example", version: .v6)
    let failing = ServerConfig(label: "Failing", url: "https://failing.example", version: .v6)
    let observedAt = Date(timeIntervalSince1970: 5_000)
    let now = observedAt.addingTimeInterval(600)
    let batch = QueryStatisticsBatch(
      servers: [working, failing],
      results: [
        working.id: .success(QuerySummary(totalQueries: 30, totalBlocked: 12)),
        failing.id: .success(QuerySummary(totalQueries: 40, totalBlocked: 25))
      ],
      topBlockedDomains: [
        working.id: .success([
          BlockedDomainCount(domain: "ads.example.com", count: 7),
          BlockedDomainCount(domain: "tracker.example.com", count: 5)
        ]),
        failing.id: .failure(.network("list down"))
      ],
      observedAt: observedAt
    )
    let outcome = WidgetStatisticsOutcome.completed(servers: [working, failing], batch: batch)

    let entry = TopBlockedDomainsProvider.entry(for: outcome, scope: .all, now: now)

    #expect(entry.status.availability == .someAvailable)
    #expect(entry.topBlocked?.totalBlocked == 12)
    #expect(
      entry.topBlocked?.domains
        == [
          BlockedDomainCount(domain: "ads.example.com", count: 7),
          BlockedDomainCount(domain: "tracker.example.com", count: 5)
        ])
  }

  @Test func configurationChangedEntryKeepsScopeAndUsesNow() {
    let server = ServerConfig(label: "Kitchen", url: "https://kitchen.example", version: .v6)
    let scope = ServerScope.server(server.id)
    let now = Date(timeIntervalSince1970: 9_000)
    let outcome = WidgetStatisticsOutcome.configurationChanged([server])

    let entry = TopBlockedDomainsProvider.entry(for: outcome, scope: scope, now: now)

    #expect(entry.base.scope == scope)
    #expect(entry.status.availability == .notChecked)
    #expect(entry.topBlocked == nil)
    #expect(entry.date == now)
  }

  @Test func guidanceOutcomesMapToGuidance() {
    let setupEntry = TopBlockedDomainsProvider.entry(
      for: .setupRequired, scope: .all, now: Date(timeIntervalSince1970: 2_000))
    let noServersEntry = TopBlockedDomainsProvider.entry(
      for: .noServers, scope: .all, now: Date(timeIntervalSince1970: 2_000))

    #expect(setupEntry.content == .guidance(.setupRequired))
    #expect(noServersEntry.content == .guidance(.noServers))
  }
}

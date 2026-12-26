import Foundation
import HoleberryCore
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
}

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
}

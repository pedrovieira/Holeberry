import AppKit
import HoleberryCore
import HoleberryCoreTestSupport
import Testing

@MainActor
@Suite("Menu gravity")
struct MenuGravityTests {
  @Test("Hidden gravity leaves no section and no extra separator")
  func hiddenGravityLeavesNoSection() throws {
    var fixture = MenuFixture()
    fixture.gravityState = .hidden
    let lines = MenuRenderer.render(fixture.buildMenu()).components(separatedBy: "\n")

    #expect(!lines.contains { $0.contains("Gravity") })
    let recentlyIndex = try #require(lines.firstIndex(of: "Recently Blocked…  ▸"))
    let settingsIndex = try #require(lines.firstIndex(of: "Settings…  ⌘,  action=openAppSettings:"))
    try #require(recentlyIndex < settingsIndex)
    #expect(Array(lines[(recentlyIndex + 1)..<settingsIndex]) == ["---"])
  }

  @Test("A v5-only setup shows the last-updated row")
  func v5OnlySetupShowsLastUpdatedRow() throws {
    var fixture = MenuFixture()
    fixture.servers = [server(id: MenuFixture.homeID, label: "Home", version: .v5)]
    fixture.gravityState = .noUpdateCapableInstances
    let lines = MenuRenderer.render(fixture.buildMenu()).components(separatedBy: "\n")

    let recentlyIndex = try #require(lines.firstIndex(of: "Recently Blocked…  ▸"))
    let settingsIndex = try #require(lines.firstIndex(of: "Settings…  ⌘,  action=openAppSettings:"))
    try #require(recentlyIndex < settingsIndex)
    #expect(
      Array(lines[(recentlyIndex + 1)..<settingsIndex]) == [
        "---", "Gravity last updated 2 hr. ago  disabled", "---"
      ])
  }

  @Test("Two v5 servers show the oldest age with at most")
  func twoV5ServersShowOldestAgeWithAtMost() throws {
    var fixture = makeTwoV5Fixture()
    fixture.querySummaries = [
      MenuFixture.homeID: QuerySummary(
        totalQueries: 1_000,
        totalBlocked: 250,
        gravityLastUpdated: MenuFixture.twoHoursAgo
      ),
      MenuFixture.officeID: QuerySummary(
        totalQueries: 500,
        totalBlocked: 50,
        gravityLastUpdated: fiveHoursAgo
      )
    ]
    fixture.gravityState = .noUpdateCapableInstances
    let item = try gravityLastUpdatedItem(in: fixture.buildMenu())

    #expect(MenuRenderer.renderRow(item) == "Gravity last updated at most 5 hr. ago  disabled")
  }

  @Test("A missing timestamp shows unknown")
  func missingTimestampShowsUnknown() throws {
    var fixture = MenuFixture()
    fixture.servers = [server(id: MenuFixture.homeID, label: "Home", version: .v5)]
    fixture.querySummaries = [
      MenuFixture.homeID: QuerySummary(totalQueries: 1_000, totalBlocked: 250)
    ]
    fixture.gravityState = .noUpdateCapableInstances
    let item = try gravityLastUpdatedItem(in: fixture.buildMenu())

    #expect(MenuRenderer.renderRow(item) == "Gravity last updated: unknown  disabled")
  }

  @Test("Two recent updates show moments ago without at most")
  func twoRecentUpdatesShowMomentsAgoWithoutAtMost() throws {
    var fixture = makeTwoV5Fixture()
    let tenSecondsAgo = Date().addingTimeInterval(-10)
    fixture.querySummaries = [
      MenuFixture.homeID: QuerySummary(
        totalQueries: 1_000,
        totalBlocked: 250,
        gravityLastUpdated: tenSecondsAgo
      ),
      MenuFixture.officeID: QuerySummary(
        totalQueries: 500,
        totalBlocked: 50,
        gravityLastUpdated: tenSecondsAgo
      )
    ]
    fixture.gravityState = .noUpdateCapableInstances
    let item = try gravityLastUpdatedItem(in: fixture.buildMenu())

    #expect(MenuRenderer.renderRow(item) == "Gravity last updated moments ago  disabled")
  }

  @Test("An update in flight shows the spinner row where the gravity row sits, between separators")
  func updatingShowsSpinnerRowInGravityPosition() throws {
    var fixture = MenuFixture()
    fixture.gravityState = .updating
    let menu = fixture.buildMenu()
    let item = try #require(menu.items.first { $0.view != nil })
    let view = try #require(item.view)

    try #require(containsSpinningProgressIndicator(in: view))
    #expect(
      MenuRenderer.render(menu) == """
        ◉ Blocking Active  disabled
        1K queries / 250 blocked · 25%  disabled
        ---
        INSTANCES  disabled
        ◉ Home  disabled
        ---
        Disable Blocking  ▸
          10 seconds  rep=10.0  action=toggleDisableBlocking:
          30 seconds  rep=30.0  action=toggleDisableBlocking:
          5 minutes  rep=300.0  action=toggleDisableBlocking:
          ---
          Indefinitely  action=toggleDisableBlocking:
          Custom…  action=disableCustomDuration:
        ---
        Recently Blocked…  ▸
        ---
        [view: Updating Gravity…]  disabled
        ---
        Settings…  ⌘,  action=openAppSettings:
        Check for Updates…  action=checkForUpdates:
        Quit  ⌘Q  action=terminate:
        """
    )
  }

  @Test("A ready v6 server without a timestamp shows a one-line Update Gravity")
  func readyV6WithoutTimestampShowsOneLineUpdateGravity() throws {
    var fixture = MenuFixture()
    fixture.querySummaries = [
      MenuFixture.homeID: QuerySummary(totalQueries: 1_000, totalBlocked: 250)
    ]
    fixture.gravityState = .ready(completedAt: [:])
    let item = try updateGravityItem(in: fixture.buildMenu())

    #expect(item.isEnabled)
    #expect(MenuRenderer.renderRow(item) == "Update Gravity  action=triggerGravityUpdate:")
  }

  @Test("Two v6 servers show the oldest update with at most")
  func twoV6ServersShowOldestUpdateWithAtMost() throws {
    var fixture = MenuFixture()
    fixture.servers = [
      server(id: MenuFixture.homeID, label: "Home", version: .v6),
      server(id: MenuFixture.officeID, label: "Office", version: .v6)
    ]
    fixture.connectionStatuses = [MenuFixture.homeID: .connected, MenuFixture.officeID: .connected]
    fixture.blockingStatuses = [MenuFixture.homeID: .enabled, MenuFixture.officeID: .enabled]
    fixture.querySummaries = [
      MenuFixture.homeID: QuerySummary(
        totalQueries: 1_000,
        totalBlocked: 250,
        gravityLastUpdated: MenuFixture.twoHoursAgo
      ),
      MenuFixture.officeID: QuerySummary(
        totalQueries: 500,
        totalBlocked: 50,
        gravityLastUpdated: fiveHoursAgo
      )
    ]
    fixture.gravityState = .ready(completedAt: [:])
    let item = try updateGravityItem(in: fixture.buildMenu())

    #expect(MenuRenderer.renderRow(item) == "Update Gravity ⏎ Updated at most 5 hr. ago  action=triggerGravityUpdate:")
  }

  @Test("A newer app completion time wins over the server timestamp")
  func newerAppCompletionTimeWins() throws {
    var fixture = MenuFixture()
    fixture.gravityState = .ready(completedAt: [MenuFixture.homeID: Date().addingTimeInterval(-10)])
    let item = try updateGravityItem(in: fixture.buildMenu())

    #expect(MenuRenderer.renderRow(item) == "Update Gravity ⏎ Updated moments ago  action=triggerGravityUpdate:")
  }

  @Test("A disconnected v6 server disables Update Gravity")
  func disconnectedV6ServerDisablesUpdateGravity() throws {
    var fixture = MenuFixture()
    fixture.connectionStatuses[MenuFixture.homeID] = .disconnected
    fixture.gravityState = .ready(completedAt: [:])
    let item = try updateGravityItem(in: fixture.buildMenu())

    #expect(!item.isEnabled)
    #expect(MenuRenderer.renderRow(item) == "Update Gravity  disabled  action=triggerGravityUpdate:")
  }

  @Test("Mixed v5 and v6 servers take the age from v6 only")
  func mixedServersTakeAgeFromV6Only() throws {
    var fixture = MenuFixture()
    fixture.servers = [
      server(id: MenuFixture.homeID, label: "Home", version: .v5),
      server(id: MenuFixture.officeID, label: "Office", version: .v6)
    ]
    fixture.connectionStatuses = [MenuFixture.homeID: .connected, MenuFixture.officeID: .connected]
    fixture.blockingStatuses = [MenuFixture.homeID: .enabled, MenuFixture.officeID: .enabled]
    fixture.querySummaries = [
      MenuFixture.homeID: QuerySummary(
        totalQueries: 1_000,
        totalBlocked: 250,
        gravityLastUpdated: fiveHoursAgo
      ),
      MenuFixture.officeID: QuerySummary(
        totalQueries: 500,
        totalBlocked: 50,
        gravityLastUpdated: MenuFixture.twoHoursAgo
      )
    ]
    fixture.gravityState = .ready(completedAt: [:])
    let item = try updateGravityItem(in: fixture.buildMenu())

    #expect(MenuRenderer.renderRow(item) == "Update Gravity ⏎ Updated 2 hr. ago  action=triggerGravityUpdate:")
  }

  private var fiveHoursAgo: Date { Date().addingTimeInterval(-(5 * 3600 + 300)) }

  private func server(id: UUID, label: String, version: PiholeVersion) -> ServerConfig {
    ServerConfig(id: id, label: label, url: "http://\(label.lowercased()).pihole", version: version)
  }

  private func makeTwoV5Fixture() -> MenuFixture {
    var fixture = MenuFixture()
    fixture.servers = [
      server(id: MenuFixture.homeID, label: "Home", version: .v5),
      server(id: MenuFixture.officeID, label: "Office", version: .v5)
    ]
    fixture.connectionStatuses = [MenuFixture.homeID: .connected, MenuFixture.officeID: .connected]
    fixture.blockingStatuses = [MenuFixture.homeID: .enabled, MenuFixture.officeID: .enabled]
    return fixture
  }

  private func gravityLastUpdatedItem(in menu: NSMenu) throws -> NSMenuItem {
    try #require(menu.items.first { $0.title.hasPrefix("Gravity last updated") })
  }

  private func updateGravityItem(in menu: NSMenu) throws -> NSMenuItem {
    try #require(menu.items.first { ($0.attributedTitle?.string ?? $0.title).hasPrefix("Update Gravity") })
  }

  private func containsSpinningProgressIndicator(in view: NSView) -> Bool {
    if let spinner = view as? NSProgressIndicator, spinner.style == .spinning { return true }
    return view.subviews.contains { containsSpinningProgressIndicator(in: $0) }
  }
}

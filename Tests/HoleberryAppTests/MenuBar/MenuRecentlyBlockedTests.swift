import AppKit
import HoleberryCore
import Testing

@MainActor
@Suite("Menu recently blocked")
struct MenuRecentlyBlockedTests {
  @Test("The baseline menu enables Recently Blocked with an empty submenu")
  func baselineMenuHasEmptyRecentlyBlockedSubmenu() throws {
    let fixture = MenuFixture()
    let menu = fixture.buildMenu()
    let item = try #require(menu.item(withTitle: "Recently Blocked..."))
    let submenu = try #require(item.submenu)

    #expect(item.isEnabled)
    #expect(MenuRenderer.renderRow(item) == "Recently Blocked...  ▸")
    #expect(submenu.items.isEmpty)
  }

  @Test("An empty provider shows the no-domains row")
  func emptyProviderShowsNoDomainsRow() throws {
    let fixture = MenuFixture()
    let submenu = try recentlyBlockedSubmenu(in: fixture.buildMenu())

    try withExtendedLifetime(fixture) {
      try updateRecentlyBlockedMenu(submenu)
      #expect(MenuRenderer.render(submenu) == "No recently blocked domains  disabled")
    }
  }

  @Test("Entries show the domain, relative age, hit count and per-domain submenu")
  func entriesShowDomainAgeHitsAndPerDomainSubmenu() throws {
    var fixture = MenuFixture()
    let timestamp = MenuFixture.twoHoursAgo
    fixture.recentBlocked = [
      BlockedDomain(
        domain: "ads.example.com",
        timestamp: timestamp,
        count: 1,
        fromClientIp: "192.168.1.10"
      ),
      BlockedDomain(
        domain: "tracker.example.net",
        timestamp: timestamp,
        count: 5,
        fromClientIp: "192.168.1.10"
      )
    ]
    let menu = fixture.buildMenu()
    let submenu = try recentlyBlockedSubmenu(in: menu)
    let settingsItem = try #require(menu.item(withTitle: "Settings…"))
    let expectedTarget = try #require(settingsItem.target)

    try withExtendedLifetime(fixture) {
      try updateRecentlyBlockedMenu(submenu)
      try #require(submenu.items.count == 2)
      #expect(MenuRenderer.renderRow(submenu.items[0]) == "ads.example.com ⏎ 2 hr. ago · 1 hit  ▸")
      #expect(MenuRenderer.renderRow(submenu.items[1]) == "tracker.example.net ⏎ 2 hr. ago · 5 hits  ▸")
      try expectPerDomainSubmenu(of: submenu.items[0], domain: "ads.example.com", expectedTarget: expectedTarget)
      try expectPerDomainSubmenu(of: submenu.items[1], domain: "tracker.example.net", expectedTarget: expectedTarget)
    }
  }

  @Test("Configured durations reach a recently blocked domain submenu")
  func configuredDurationsReachRecentlyBlockedDomainSubmenu() throws {
    var fixture = MenuFixture()
    fixture.recentBlocked = [
      BlockedDomain(
        domain: "ads.example.com",
        timestamp: MenuFixture.twoHoursAgo,
        fromClientIp: "192.168.1.10"
      )
    ]
    fixture.durations = [3_600, 90].map { UnblockDurationEntry(seconds: TimeInterval($0)) }
    let submenu = try recentlyBlockedSubmenu(in: fixture.buildMenu())

    try withExtendedLifetime(fixture) {
      try updateRecentlyBlockedMenu(submenu)
      try #require(submenu.items.count == 1)
      let domainSubmenu = try #require(submenu.items[0].submenu)
      let scoper = try #require(domainSubmenu.delegate as? DurationShortcutScoper)
      scoper.menuWillOpen(domainSubmenu)
      #expect(
        MenuRenderer.render(domainSubmenu) == """
          1 hour  ⌘1  rep={domain="ads.example.com", duration=3600.0, source=recentlyBlocked}  action=disableURLDurationAction:
          1 minute 30 seconds  ⌘2  rep={domain="ads.example.com", duration=90.0, source=recentlyBlocked}  action=disableURLDurationAction:
          ---
          Add to allowlist  ⇧⌘A  rep={domain="ads.example.com", duration=nil, source=recentlyBlocked}  action=addToAllowlistAction:
          Custom...  ⇧⌘C  rep={domain="ads.example.com", duration=nil, source=recentlyBlocked}  action=disableURLWithCustomTime:
          """
      )
    }
  }

  @Test("Only the entry from this Mac carries the client marker")
  func onlyLocalClientEntryCarriesMarker() throws {
    var fixture = MenuFixture()
    let timestamp = MenuFixture.twoHoursAgo
    fixture.showAllClients = true
    fixture.userIP = "192.168.1.10"
    fixture.recentBlocked = [
      BlockedDomain(domain: "ads.example.com", timestamp: timestamp, fromClientIp: "192.168.1.10"),
      BlockedDomain(domain: "tracker.example.net", timestamp: timestamp, fromClientIp: "192.168.1.20")
    ]
    let submenu = try recentlyBlockedSubmenu(in: fixture.buildMenu())

    try updateRecentlyBlockedMenu(submenu)
    try #require(submenu.items.count == 2)
    #expect(MenuRenderer.renderRow(submenu.items[0]) == "ads.example.com ⏎ 2 hr. ago · 1 hit  img  ▸")
    #expect(MenuRenderer.renderRow(submenu.items[1]) == "tracker.example.net ⏎ 2 hr. ago · 1 hit  ▸")
  }

  @Test("The client marker requires showAllClients and a matching user IP")
  func markerRequiresShowAllClientsAndMatchingUserIP() throws {
    let timestamp = MenuFixture.twoHoursAgo
    let entry = BlockedDomain(domain: "ads.example.com", timestamp: timestamp, fromClientIp: "192.168.1.10")

    var hiddenClients = MenuFixture()
    hiddenClients.showAllClients = false
    hiddenClients.userIP = "192.168.1.10"
    hiddenClients.recentBlocked = [entry]
    let hiddenSubmenu = try recentlyBlockedSubmenu(in: hiddenClients.buildMenu())
    try updateRecentlyBlockedMenu(hiddenSubmenu)
    try #require(hiddenSubmenu.items.count == 1)
    #expect(MenuRenderer.renderRow(hiddenSubmenu.items[0]) == "ads.example.com ⏎ 2 hr. ago · 1 hit  ▸")

    var missingUserIP = MenuFixture()
    missingUserIP.showAllClients = true
    missingUserIP.userIP = nil
    missingUserIP.recentBlocked = [entry]
    let missingIPSubmenu = try recentlyBlockedSubmenu(in: missingUserIP.buildMenu())
    try updateRecentlyBlockedMenu(missingIPSubmenu)
    try #require(missingIPSubmenu.items.count == 1)
    #expect(MenuRenderer.renderRow(missingIPSubmenu.items[0]) == "ads.example.com ⏎ 2 hr. ago · 1 hit  ▸")
  }

  @Test("Opening the submenu again re-reads the provider")
  func openingAgainReReadsProvider() throws {
    var entries = [
      BlockedDomain(
        domain: "ads.example.com",
        timestamp: MenuFixture.twoHoursAgo,
        fromClientIp: "192.168.1.10"
      )
    ]
    var fixture = MenuFixture()
    fixture.recentBlockedProvider = { entries }
    let submenu = try recentlyBlockedSubmenu(in: fixture.buildMenu())

    try updateRecentlyBlockedMenu(submenu)
    try #require(submenu.items.count == 1)
    #expect(MenuRenderer.renderRow(submenu.items[0]) == "ads.example.com ⏎ 2 hr. ago · 1 hit  ▸")

    entries = [
      BlockedDomain(
        domain: "tracker.example.net",
        timestamp: MenuFixture.twoHoursAgo,
        count: 3,
        fromClientIp: "192.168.1.10"
      )
    ]
    try updateRecentlyBlockedMenu(submenu)
    try #require(submenu.items.count == 1)
    #expect(MenuRenderer.renderRow(submenu.items[0]) == "tracker.example.net ⏎ 2 hr. ago · 3 hits  ▸")
  }

  @Test("Recently Blocked is disabled offline or without a healthy instance")
  func recentlyBlockedDisabledOfflineOrWithoutHealthyInstance() throws {
    var offline = MenuFixture()
    offline.isConnected = false
    let offlineItem = try #require(offline.buildMenu().item(withTitle: "Recently Blocked..."))
    #expect(MenuRenderer.renderRow(offlineItem) == "Recently Blocked...  disabled  ▸")

    var unhealthy = MenuFixture()
    unhealthy.connectionStatuses[MenuFixture.homeID] = .disconnected
    let unhealthyItem = try #require(unhealthy.buildMenu().item(withTitle: "Recently Blocked..."))
    #expect(MenuRenderer.renderRow(unhealthyItem) == "Recently Blocked...  disabled  ▸")
  }

  private func recentlyBlockedSubmenu(in menu: NSMenu) throws -> RecentlyBlockedMenu {
    let item = try #require(menu.item(withTitle: "Recently Blocked..."))
    return try #require(item.submenu as? RecentlyBlockedMenu)
  }

  /// Requires the self-delegate wiring, then fills the submenu through the delegate.
  private func updateRecentlyBlockedMenu(_ menu: RecentlyBlockedMenu) throws {
    try #require(menu.delegate === menu)
    menu.delegate?.menuNeedsUpdate?(menu)
  }

  private func expectPerDomainSubmenu(of item: NSMenuItem, domain: String, expectedTarget: AnyObject) throws {
    let submenu = try #require(item.submenu)
    let scoper = try #require(submenu.delegate as? DurationShortcutScoper)
    scoper.menuWillOpen(submenu)

    #expect(
      MenuRenderer.render(submenu) == """
        10 seconds  ⌘1  rep={domain="\(domain)", duration=10.0, source=recentlyBlocked}  action=disableURLDurationAction:
        30 seconds  ⌘2  rep={domain="\(domain)", duration=30.0, source=recentlyBlocked}  action=disableURLDurationAction:
        5 minutes  ⌘3  rep={domain="\(domain)", duration=300.0, source=recentlyBlocked}  action=disableURLDurationAction:
        ---
        Add to allowlist  ⇧⌘A  rep={domain="\(domain)", duration=nil, source=recentlyBlocked}  action=addToAllowlistAction:
        Custom...  ⇧⌘C  rep={domain="\(domain)", duration=nil, source=recentlyBlocked}  action=disableURLWithCustomTime:
        """
    )

    for submenuItem in submenu.items where submenuItem.action != nil {
      try #require(submenuItem.target === expectedTarget)
    }
  }
}

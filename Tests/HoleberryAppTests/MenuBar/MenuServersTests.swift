import AppKit
import HoleberryCore
import HoleberryCoreTestSupport
import Testing

@MainActor
@Suite("Menu servers")
struct MenuServersTests {
  @Test("A disconnected network disables blocking controls but keeps the menu")
  func disconnectedReachabilityDisablesBlockingControls() {
    var fixture = MenuFixture()
    fixture.isConnected = false
    let rendered = MenuRenderer.render(fixture.buildMenu())

    #expect(
      rendered == """
        Disconnected  disabled
        ---
        INSTANCES  disabled
        ◉ Home  disabled
        ---
        Disable Blocking  disabled  ▸
          10 seconds  disabled  rep=10.0  action=toggleDisableBlocking:
          30 seconds  disabled  rep=30.0  action=toggleDisableBlocking:
          5 minutes  disabled  rep=300.0  action=toggleDisableBlocking:
          ---
          Indefinitely  disabled  action=toggleDisableBlocking:
          Custom…  disabled  action=disableCustomDuration:
        ---
        Recently Blocked…  disabled  ▸
        ---
        Update Gravity ⏎ Updated 2 hr. ago  action=triggerGravityUpdate:
        ---
        Settings…  ⌘,  action=openAppSettings:
        Check for Updates…  action=checkForUpdates:
        Quit  ⌘Q  action=terminate:
        """
    )
  }

  @Test("Server dots are gray while the Mac is offline")
  func offlineServerDotsAreGray() {
    let gray = MenuItemFactory.dotAttachment(color: ServerStatusColor.inactive.nsColor)
      .image?.tiffRepresentation
    let green = MenuItemFactory.dotAttachment(color: ServerStatusColor.healthy.nsColor)
      .image?.tiffRepresentation
    #expect(gray != nil)
    #expect(green != nil)

    let lastKnownStates: [(ConnectionStatus, BlockingStatus)] = [
      (.connected, .enabled),
      (.connected, .disabled(.indefinite)),
      (.disconnected, .enabled)
    ]
    for (connectionStatus, blockingStatus) in lastKnownStates {
      var fixture = MenuFixture()
      fixture.isConnected = false
      fixture.connectionStatuses = [MenuFixture.homeID: connectionStatus]
      fixture.blockingStatuses = [MenuFixture.homeID: blockingStatus]
      let dot = homeDotImage(in: fixture.buildMenu())?.tiffRepresentation

      #expect(dot == gray, "\(connectionStatus), \(blockingStatus)")
    }

    let onlineDot = homeDotImage(in: MenuFixture().buildMenu())?.tiffRepresentation

    #expect(onlineDot == green)
    #expect(onlineDot != gray)
  }

  @Test("No servers show the configuration prompt")
  func noServersConnectedShowsConfigurationStatus() {
    var fixture = MenuFixture()
    fixture.servers = []
    fixture.connectionStatuses = [:]
    fixture.connectionStates = [:]
    fixture.blockingStatuses = [:]
    fixture.querySummaries = [:]
    let rendered = MenuRenderer.render(fixture.buildMenu())

    #expect(
      rendered == """
        No servers configured ⏎ Configure in Settings…  action=openAppSettings:  img
        ---
        Disable Blocking  disabled  ▸
          10 seconds  disabled  rep=10.0  action=toggleDisableBlocking:
          30 seconds  disabled  rep=30.0  action=toggleDisableBlocking:
          5 minutes  disabled  rep=300.0  action=toggleDisableBlocking:
          ---
          Indefinitely  disabled  action=toggleDisableBlocking:
          Custom…  disabled  action=disableCustomDuration:
        ---
        Recently Blocked…  disabled  ▸
        ---
        Settings…  ⌘,  action=openAppSettings:
        Check for Updates…  action=checkForUpdates:
        Quit  ⌘Q  action=terminate:
        """
    )
  }

  @Test("No servers and no network show the disconnected status")
  func noServersDisconnectedShowsDisconnectedStatus() {
    var fixture = MenuFixture()
    fixture.isConnected = false
    fixture.servers = []
    fixture.connectionStatuses = [:]
    fixture.connectionStates = [:]
    fixture.blockingStatuses = [:]
    fixture.querySummaries = [:]
    let rendered = MenuRenderer.render(fixture.buildMenu())

    #expect(
      rendered == """
        Disconnected  disabled
        ---
        Disable Blocking  disabled  ▸
          10 seconds  disabled  rep=10.0  action=toggleDisableBlocking:
          30 seconds  disabled  rep=30.0  action=toggleDisableBlocking:
          5 minutes  disabled  rep=300.0  action=toggleDisableBlocking:
          ---
          Indefinitely  disabled  action=toggleDisableBlocking:
          Custom…  disabled  action=disableCustomDuration:
        ---
        Recently Blocked…  disabled  ▸
        ---
        Settings…  ⌘,  action=openAppSettings:
        Check for Updates…  action=checkForUpdates:
        Quit  ⌘Q  action=terminate:
        """
    )
  }

  @Test("Two servers show combined header stats and per-instance stats")
  func twoServersShowCombinedHeaderAndPerInstanceStats() {
    let rendered = MenuRenderer.render(makeTwoServerFixture().buildMenu())

    #expect(
      rendered == """
        ◉ Blocking Active  disabled
        1.5K queries / 300 blocked · 20%  disabled
        ---
        INSTANCES  disabled
        ◉ Home ⏎ 1K queries / 250 blocked · 25%  disabled
        ◉ Office ⏎ 500 queries / 50 blocked · 10%  disabled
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
        Update Gravity ⏎ Updated 2 hr. ago  action=triggerGravityUpdate:
        ---
        Settings…  ⌘,  action=openAppSettings:
        Check for Updates…  action=checkForUpdates:
        Quit  ⌘Q  action=terminate:
        """
    )
  }

  @Test("Per-instance stats can be hidden")
  func perInstanceStatsCanBeHidden() {
    var fixture = makeTwoServerFixture()
    fixture.showPerInstanceStats = false
    let rendered = MenuRenderer.render(fixture.buildMenu())

    #expect(
      rendered == """
        ◉ Blocking Active  disabled
        1.5K queries / 300 blocked · 20%  disabled
        ---
        INSTANCES  disabled
        ◉ Home  disabled
        ◉ Office  disabled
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
        Update Gravity ⏎ Updated 2 hr. ago  action=triggerGravityUpdate:
        ---
        Settings…  ⌘,  action=openAppSettings:
        Check for Updates…  action=checkForUpdates:
        Quit  ⌘Q  action=terminate:
        """
    )
  }

  @Test("One disconnected server makes the header unreachable")
  func oneDisconnectedServerMakesHeaderUnreachable() {
    var fixture = makeTwoServerFixture()
    fixture.connectionStatuses[MenuFixture.officeID] = .disconnected
    let rendered = MenuRenderer.render(fixture.buildMenu())

    #expect(
      rendered == """
        ◉ Server Unreachable  disabled
        1.5K queries / 300 blocked · 20%  disabled
        ---
        INSTANCES  disabled
        ◉ Home  disabled
        ◉ Office  disabled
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
        Update Gravity ⏎ Updated 2 hr. ago  action=triggerGravityUpdate:
        ---
        Settings…  ⌘,  action=openAppSettings:
        Check for Updates…  action=checkForUpdates:
        Quit  ⌘Q  action=terminate:
        """
    )
  }

  @Test("One server never shows per-instance stats")
  func oneServerNeverShowsPerInstanceStats() {
    let rendered = MenuRenderer.render(MenuFixture().buildMenu())

    #expect(
      rendered == """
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
        Update Gravity ⏎ Updated 2 hr. ago  action=triggerGravityUpdate:
        ---
        Settings…  ⌘,  action=openAppSettings:
        Check for Updates…  action=checkForUpdates:
        Quit  ⌘Q  action=terminate:
        """
    )
  }

  @Test("A server without a label shows its URL")
  func serverWithoutLabelShowsURL() {
    var fixture = MenuFixture()
    fixture.servers = [
      ServerConfig(id: MenuFixture.homeID, label: nil, url: "http://pi.hole", version: .v6)
    ]
    let rendered = MenuRenderer.render(fixture.buildMenu())

    #expect(
      rendered == """
        ◉ Blocking Active  disabled
        1K queries / 250 blocked · 25%  disabled
        ---
        INSTANCES  disabled
        ◉ http://pi.hole  disabled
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
        Update Gravity ⏎ Updated 2 hr. ago  action=triggerGravityUpdate:
        ---
        Settings…  ⌘,  action=openAppSettings:
        Check for Updates…  action=checkForUpdates:
        Quit  ⌘Q  action=terminate:
        """
    )
  }

  @Test("A server icon adds a second attachment to the instance row")
  func serverIconAddsSecondAttachment() {
    var fixture = MenuFixture()
    fixture.servers = [
      ServerConfig(id: MenuFixture.homeID, label: "Home", icon: "house", url: "http://pi.hole", version: .v6)
    ]
    let rendered = MenuRenderer.render(fixture.buildMenu())

    #expect(
      rendered == """
        ◉ Blocking Active  disabled
        1K queries / 250 blocked · 25%  disabled
        ---
        INSTANCES  disabled
        ◉ ◉ Home  disabled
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
        Update Gravity ⏎ Updated 2 hr. ago  action=triggerGravityUpdate:
        ---
        Settings…  ⌘,  action=openAppSettings:
        Check for Updates…  action=checkForUpdates:
        Quit  ⌘Q  action=terminate:
        """
    )
  }

  @Test("A missing connection status disables blocking and Recently Blocked")
  func missingConnectionStatusDisablesBlockingAndRecentlyBlocked() {
    var fixture = MenuFixture()
    fixture.connectionStatuses = [:]
    let rendered = MenuRenderer.render(fixture.buildMenu())

    #expect(
      rendered == """
        ◉ Server Unreachable  disabled
        1K queries / 250 blocked · 25%  disabled
        ---
        INSTANCES  disabled
        ◉ Home  disabled
        ---
        Disable Blocking  disabled  ▸
          10 seconds  disabled  rep=10.0  action=toggleDisableBlocking:
          30 seconds  disabled  rep=30.0  action=toggleDisableBlocking:
          5 minutes  disabled  rep=300.0  action=toggleDisableBlocking:
          ---
          Indefinitely  disabled  action=toggleDisableBlocking:
          Custom…  disabled  action=disableCustomDuration:
        ---
        Recently Blocked…  disabled  ▸
        ---
        Update Gravity  disabled  action=triggerGravityUpdate:
        ---
        Settings…  ⌘,  action=openAppSettings:
        Check for Updates…  action=checkForUpdates:
        Quit  ⌘Q  action=terminate:
        """
    )
  }

  @Test("Summary counts use compact notation")
  func summaryCountsUseCompactNotation() {
    var zero = MenuFixture()
    zero.querySummaries = [
      MenuFixture.homeID: QuerySummary(
        totalQueries: 0,
        totalBlocked: 0,
        gravityLastUpdated: MenuFixture.twoHoursAgo
      )
    ]
    #expect(
      MenuRenderer.render(zero.buildMenu()) == """
        ◉ Blocking Active  disabled
        0 queries / 0 blocked · 0%  disabled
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
        Update Gravity ⏎ Updated 2 hr. ago  action=triggerGravityUpdate:
        ---
        Settings…  ⌘,  action=openAppSettings:
        Check for Updates…  action=checkForUpdates:
        Quit  ⌘Q  action=terminate:
        """
    )

    var large = MenuFixture()
    large.querySummaries = [
      MenuFixture.homeID: QuerySummary(
        totalQueries: 12_345,
        totalBlocked: 1_234,
        gravityLastUpdated: MenuFixture.twoHoursAgo
      )
    ]
    #expect(
      MenuRenderer.render(large.buildMenu()) == """
        ◉ Blocking Active  disabled
        12K queries / 1.2K blocked · 10%  disabled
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
        Update Gravity ⏎ Updated 2 hr. ago  action=triggerGravityUpdate:
        ---
        Settings…  ⌘,  action=openAppSettings:
        Check for Updates…  action=checkForUpdates:
        Quit  ⌘Q  action=terminate:
        """
    )
  }

  private func homeDotImage(in menu: NSMenu) -> NSImage? {
    guard
      let row = menu.items.first(where: { $0.attributedTitle?.string.contains("Home") == true }),
      let title = row.attributedTitle,
      let attachment = title.attribute(.attachment, at: 0, effectiveRange: nil) as? NSTextAttachment
    else { return nil }
    return attachment.image
  }

  private func makeTwoServerFixture() -> MenuFixture {
    var fixture = MenuFixture()
    fixture.servers = [MenuFixture.home, MenuFixture.office]
    fixture.connectionStatuses = [MenuFixture.homeID: .connected, MenuFixture.officeID: .connected]
    fixture.blockingStatuses = [MenuFixture.homeID: .enabled, MenuFixture.officeID: .enabled]
    fixture.querySummaries = [
      MenuFixture.homeID: QuerySummary(
        totalQueries: 1_000,
        totalBlocked: 250,
        gravityLastUpdated: MenuFixture.twoHoursAgo
      ),
      MenuFixture.officeID: QuerySummary(totalQueries: 500, totalBlocked: 50)
    ]
    return fixture
  }
}

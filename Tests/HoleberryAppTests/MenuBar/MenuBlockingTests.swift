import AppKit
import HoleberryCore
import Testing

@MainActor
@Suite("Menu blocking")
struct MenuBlockingTests {
  @Test("Mixed blocking states show Blocking Partially Active")
  func mixedBlockingStateShowsPartiallyActive() {
    var fixture = MenuFixture()
    fixture.servers = [MenuFixture.home, MenuFixture.office]
    fixture.connectionStatuses = [MenuFixture.homeID: .connected, MenuFixture.officeID: .connected]
    fixture.blockingStatuses = [
      MenuFixture.homeID: .enabled,
      MenuFixture.officeID: .disabled(.indefinite)
    ]
    fixture.querySummaries = [
      MenuFixture.homeID: QuerySummary(
        totalQueries: 1_000,
        totalBlocked: 250,
        gravityLastUpdated: MenuFixture.twoHoursAgo
      ),
      MenuFixture.officeID: QuerySummary(totalQueries: 500, totalBlocked: 50)
    ]
    let rendered = MenuRenderer.render(fixture.buildMenu())

    #expect(
      rendered == """
        ◉ Blocking Partially Active  disabled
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
          Custom...  action=disableCustomDuration:
        ---
        Recently Blocked...  ▸
        ---
        Update Gravity ⏎ Updated 2 hr. ago  action=triggerGravityUpdate:
        ---
        Settings…  ⌘,  action=openAppSettings:
        Check for Updates…  action=checkForUpdates:
        Quit  ⌘Q  action=terminate:
        """
    )
  }

  @Test("A disabled status without a running timer keeps the Disable Blocking submenu")
  func disabledWithoutTimerKeepsDisableSubmenu() {
    var fixture = MenuFixture()
    fixture.blockingStatuses = [MenuFixture.homeID: .disabled(.indefinite)]
    fixture.isTimerDisabled = false
    let rendered = MenuRenderer.render(fixture.buildMenu())

    #expect(
      rendered == """
        ◉ Blocking Disabled  disabled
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
          Custom...  action=disableCustomDuration:
        ---
        Recently Blocked...  ▸
        ---
        Update Gravity ⏎ Updated 2 hr. ago  action=triggerGravityUpdate:
        ---
        Settings…  ⌘,  action=openAppSettings:
        Check for Updates…  action=checkForUpdates:
        Quit  ⌘Q  action=terminate:
        """
    )
  }

  @Test(
    "A running timer shows Re-Enable Blocking instead of the submenu",
    arguments: [120, nil] as [TimeInterval?]
  )
  func timerDisabledShowsReEnableBlocking(remainingSeconds: TimeInterval?) {
    var fixture = MenuFixture()
    let timer: DisableTimer = remainingSeconds.map { .remaining($0) } ?? .indefinite
    fixture.blockingStatuses = [MenuFixture.homeID: .disabled(timer)]
    fixture.isTimerDisabled = true
    let rendered = MenuRenderer.render(fixture.buildMenu())

    #expect(
      rendered == """
        ◉ Blocking Disabled  disabled
        1K queries / 250 blocked · 25%  disabled
        ---
        INSTANCES  disabled
        ◉ Home  disabled
        ---
        Re-Enable Blocking  action=reEnableBlocking:
        ---
        Recently Blocked...  ▸
        ---
        Update Gravity ⏎ Updated 2 hr. ago  action=triggerGravityUpdate:
        ---
        Settings…  ⌘,  action=openAppSettings:
        Check for Updates…  action=checkForUpdates:
        Quit  ⌘Q  action=terminate:
        """
    )
  }

  @Test("Re-Enable Blocking is disabled when the network is offline")
  func reEnableBlockingDisabledWhenOffline() {
    var fixture = MenuFixture()
    fixture.isConnected = false
    fixture.blockingStatuses = [MenuFixture.homeID: .disabled(.remaining(120))]
    fixture.isTimerDisabled = true
    let rendered = MenuRenderer.render(fixture.buildMenu())

    #expect(
      rendered == """
        Disconnected  disabled
        ---
        INSTANCES  disabled
        ◉ Home  disabled
        ---
        Re-Enable Blocking  disabled  action=reEnableBlocking:
        ---
        Recently Blocked...  disabled  ▸
        ---
        Update Gravity ⏎ Updated 2 hr. ago  action=triggerGravityUpdate:
        ---
        Settings…  ⌘,  action=openAppSettings:
        Check for Updates…  action=checkForUpdates:
        Quit  ⌘Q  action=terminate:
        """
    )
  }

  @Test("Re-Enable Blocking is disabled without servers")
  func reEnableBlockingDisabledWithoutServers() {
    var fixture = MenuFixture()
    fixture.isTimerDisabled = true
    fixture.servers = []
    fixture.connectionStatuses = [:]
    fixture.connectionStates = [:]
    fixture.blockingStatuses = [:]
    fixture.querySummaries = [:]
    let rendered = MenuRenderer.render(fixture.buildMenu())

    #expect(
      rendered == """
        No instances configured ⏎ Configure in Settings…  action=openAppSettings:  img
        ---
        Re-Enable Blocking  disabled  action=reEnableBlocking:
        ---
        Recently Blocked...  disabled  ▸
        ---
        Settings…  ⌘,  action=openAppSettings:
        Check for Updates…  action=checkForUpdates:
        Quit  ⌘Q  action=terminate:
        """
    )
  }

  @Test("Re-Enable Blocking is disabled when no server is connected")
  func reEnableBlockingDisabledWhenNoServerIsConnected() throws {
    var fixture = MenuFixture()
    fixture.isTimerDisabled = true
    fixture.blockingStatuses = [MenuFixture.homeID: .disabled(.remaining(120))]
    fixture.connectionStatuses[MenuFixture.homeID] = .disconnected
    let item = try #require(fixture.buildMenu().item(withTitle: "Re-Enable Blocking"))

    #expect(MenuRenderer.renderRow(item) == "Re-Enable Blocking  disabled  action=reEnableBlocking:")
  }
}

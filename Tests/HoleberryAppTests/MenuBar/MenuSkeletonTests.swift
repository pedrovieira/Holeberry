import AppKit
import HoleberryCore
import Testing

@MainActor
@Suite("Menu skeleton")
struct MenuSkeletonTests {
  enum SettingsTailScenario: String, CaseIterable, Sendable {
    case baseline
    case noServers
    case offline
    case twoServers
    case browserTab
    case timerDisabled
  }

  // Rows 1, 2
  @Test("The baseline fixture renders the full menu in fixed section order")
  func baselineFixtureRendersFullMenu() {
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
          Custom...  action=disableCustomDuration:
        ---
        Recently Blocked...  ▸
        ---
        Update Gravity ⏎ Updated 2 hr. ago  action=triggerGravityUpdate:
        ---
        ---
        Settings…  ⌘,  action=openAppSettings:
        Check for Updates…  action=checkForUpdates:
        Quit  ⌘Q  action=terminate:
        """
    )
  }

  // Row 3
  @Test(
    "Settings, updates and quit are last and always enabled",
    arguments: SettingsTailScenario.allCases
  )
  func settingsUpdatesAndQuitStayLastAndEnabled(scenario: SettingsTailScenario) {
    let fixture = makeFixture(for: scenario)
    let lines = MenuRenderer.render(fixture.buildMenu()).components(separatedBy: "\n")

    #expect(
      Array(lines.suffix(3)) == [
        "Settings…  ⌘,  action=openAppSettings:",
        "Check for Updates…  action=checkForUpdates:",
        "Quit  ⌘Q  action=terminate:"
      ])
  }

  // Row 4
  @Test("The root menu and duration submenus disable automatic enablement")
  func rootAndDurationMenusDisableAutomaticEnablement() throws {
    let menu = MenuFixture().buildMenu()
    #expect(menu.autoenablesItems == false)

    let blockingSubmenu = try #require(menu.item(withTitle: "Disable Blocking")?.submenu)
    #expect(blockingSubmenu.autoenablesItems == false)

    var browserFixture = MenuFixture()
    browserFixture.browserTabStatus = .url(.safari, "example.com")
    let browserMenu = browserFixture.buildMenu()
    let domainSubmenu = try #require(browserMenu.item(withTitle: "Unblock example.com")?.submenu)
    #expect(domainSubmenu.autoenablesItems == false)
  }

  private func makeFixture(for scenario: SettingsTailScenario) -> MenuFixture {
    switch scenario {
    case .baseline:
      return MenuFixture()
    case .noServers:
      var fixture = MenuFixture()
      fixture.servers = []
      fixture.connectionStatuses = [:]
      fixture.connectionStates = [:]
      fixture.blockingStatuses = [:]
      fixture.querySummaries = [:]
      return fixture
    case .offline:
      var fixture = MenuFixture()
      fixture.isConnected = false
      return fixture
    case .twoServers:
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
    case .browserTab:
      var fixture = MenuFixture()
      fixture.browserTabStatus = .url(.safari, "example.com")
      return fixture
    case .timerDisabled:
      var fixture = MenuFixture()
      fixture.isTimerDisabled = true
      return fixture
    }
  }
}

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
    case permissionDenied
    case timerDisabled
    case gravityHidden
    case gravityUpdating
    case gravityNotSupported
    case noServersOffline
  }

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
        Settings…  ⌘,  action=openAppSettings:
        Check for Updates…  action=checkForUpdates:
        Quit  ⌘Q  action=terminate:
        """
    )
  }

  @Test(
    "Settings, updates and quit are last, and enabled when the updater is ready",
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

  @Test(
    "The updates row follows the updater state",
    arguments: [
      (true, false, "Check for Updates…  action=checkForUpdates:"),
      (true, true, "Check for Updates…  action=checkForUpdates:"),
      (false, true, "Checking for Updates…  disabled  action=checkForUpdates:"),
      (false, false, "Check for Updates…  disabled  action=checkForUpdates:")
    ]
  )
  func updatesRowFollowsUpdaterState(canCheck: Bool, inSession: Bool, expected: String) {
    var fixture = MenuFixture()
    fixture.canCheckForUpdates = canCheck
    fixture.isUpdateSessionInProgress = inSession
    let lines = MenuRenderer.render(fixture.buildMenu()).components(separatedBy: "\n")

    #expect(
      Array(lines.suffix(3)) == [
        "Settings…  ⌘,  action=openAppSettings:",
        expected,
        "Quit  ⌘Q  action=terminate:"
      ])
  }

  @Test(
    "The menu has no adjacent, leading or trailing separators",
    arguments: SettingsTailScenario.allCases
  )
  func menuHasNoAdjacentLeadingOrTrailingSeparators(scenario: SettingsTailScenario) {
    requireSeparatorPlacement(in: makeFixture(for: scenario).buildMenu())
  }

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

  @Test(
    "Every action item targets the shared menu action target",
    arguments: [
      SettingsTailScenario.baseline,
      .browserTab,
      .permissionDenied,
      .noServers,
      .timerDisabled
    ]
  )
  func actionItemsTargetTheSharedActionTarget(scenario: SettingsTailScenario) throws {
    let menu = makeFixture(for: scenario).buildMenu()
    let settingsItem = try #require(menu.item(withTitle: "Settings…"))
    let expectedTarget = try #require(settingsItem.target)

    try requireActionTargets(in: menu, expected: expectedTarget)
  }

  @Test("A hidden item still renders with a hidden marker")
  func hiddenItemRendersWithHiddenMarker() {
    let menu = NSMenu()
    let item = NSMenuItem(title: "Check for Updates…", action: nil, keyEquivalent: "")
    item.isHidden = true
    menu.addItem(item)

    #expect(MenuRenderer.render(menu) == "Check for Updates…  hidden")
  }

  private func makeFixture(for scenario: SettingsTailScenario) -> MenuFixture {
    switch scenario {
    case .baseline:
      return MenuFixture()
    case .noServers, .noServersOffline:
      return makeNoServersFixture(isConnected: scenario == .noServers)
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
    case .permissionDenied:
      var fixture = MenuFixture()
      fixture.browserTabStatus = .permissionDenied(.chrome, .automation)
      return fixture
    case .timerDisabled:
      var fixture = MenuFixture()
      fixture.isTimerDisabled = true
      return fixture
    case .gravityHidden:
      var fixture = MenuFixture()
      fixture.gravityState = .hidden
      return fixture
    case .gravityUpdating:
      var fixture = MenuFixture()
      fixture.gravityState = .updating
      return fixture
    case .gravityNotSupported:
      var fixture = MenuFixture()
      fixture.gravityState = .noUpdateCapableInstances
      return fixture
    }
  }

  /// A fixture with no servers; the connected and offline variants share it.
  private func makeNoServersFixture(isConnected: Bool) -> MenuFixture {
    var fixture = MenuFixture()
    fixture.isConnected = isConnected
    fixture.servers = []
    fixture.connectionStatuses = [:]
    fixture.connectionStates = [:]
    fixture.blockingStatuses = [:]
    fixture.querySummaries = [:]
    return fixture
  }

  /// Fails when a menu starts or ends with a separator, or has two in a row.
  private func requireSeparatorPlacement(in menu: NSMenu) {
    #expect(menu.items.first?.isSeparatorItem != true)
    #expect(menu.items.last?.isSeparatorItem != true)

    for (index, item) in menu.items.enumerated() where item.isSeparatorItem && index > 0 {
      #expect(!menu.items[index - 1].isSeparatorItem)
    }

    for item in menu.items {
      if let submenu = item.submenu {
        requireSeparatorPlacement(in: submenu)
      }
    }
  }

  /// `terminate:` has a nil target (first responder) — MenuBuilder.swift:682-686.
  /// AppKit supplies `submenuAction:`; every other action targets the shared `MenuActionTarget`.
  private func requireActionTargets(in menu: NSMenu, expected: AnyObject) throws {
    for item in menu.items {
      if let action = item.action {
        let selector = NSStringFromSelector(action)
        if selector == "terminate:" {
          try #require(item.target == nil)
        } else if selector != "submenuAction:" {
          try #require(item.target === expected)
        }
      }
      if let submenu = item.submenu {
        try requireActionTargets(in: submenu, expected: expected)
      }
    }
  }
}

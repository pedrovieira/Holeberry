import AppKit
import HoleberryCore
import Testing

@MainActor
@Suite("Menu browser tab")
struct MenuBrowserTabTests {
  enum PermissionDeniedCase: String, CaseIterable, Sendable {
    case chrome
    case firefox

    var status: ResolvedBrowserTab {
      switch self {
      case .chrome: .permissionDenied(.chrome, .automation)
      case .firefox: .permissionDenied(.firefox, .filesAndFolders)
      }
    }

    var expectedRow: String {
      switch self {
      case .chrome:
        "Google Chrome Permission Denied. Enable Permission…  rep=automation  action=openBrowserPermissionSettingsAction:"
      case .firefox:
        "Firefox Permission Denied. Enable Permission…  rep=filesAndFolders  action=openBrowserPermissionSettingsAction:"
      }
    }
  }

  @Test("A disabled browser tab adds no browser section")
  func disabledBrowserTabAddsNoBrowserSection() throws {
    let rendered = MenuRenderer.render(MenuFixture().buildMenu())

    #expect(!rendered.contains("No browser detected"))
    #expect(!rendered.contains("Unblock "))
    #expect(!rendered.contains("Permission Denied"))
    #expect(!rendered.contains("Could not get tab URL"))

    let lines = rendered.components(separatedBy: "\n")
    let customIndex = try #require(lines.firstIndex(of: "  Custom...  action=disableCustomDuration:"))
    let recentlyIndex = try #require(lines.firstIndex(of: "Recently Blocked...  ▸"))
    try #require(customIndex < recentlyIndex)
    #expect(Array(lines[(customIndex + 1)..<recentlyIndex]) == ["---"])
  }

  @Test("No browser shows a disabled row after the blocking section")
  func noBrowserShowsDisabledRowAfterBlocking() throws {
    var fixture = MenuFixture()
    fixture.browserTabStatus = .noBrowser
    let menu = fixture.buildMenu()
    let item = try #require(menu.items.first { $0.title == "No browser detected" })

    #expect(MenuRenderer.renderRow(item) == "No browser detected  disabled")

    let lines = MenuRenderer.render(menu).components(separatedBy: "\n")
    let rowIndex = try #require(lines.firstIndex(of: "No browser detected  disabled"))
    let blockingIndex = try #require(lines.firstIndex(of: "Disable Blocking  ▸"))
    try #require(rowIndex > blockingIndex)
    try #require(rowIndex + 2 < lines.count)
    #expect(lines[rowIndex - 1] == "---")
    #expect(lines[rowIndex + 1] == "---")
    #expect(lines[rowIndex + 2] == "Recently Blocked...  ▸")
  }

  @Test("The browser row is followed by one separator and Recently Blocked")
  func browserRowIsFollowedBySeparatorAndRecentlyBlocked() throws {
    var fixture = MenuFixture()
    fixture.browserTabStatus = .url(.safari, "example.com")
    let menu = fixture.buildMenu()
    let item = try #require(menu.items.first { $0.title == "Unblock example.com" })

    #expect(MenuRenderer.renderRow(item) == "Unblock example.com  ▸")

    let items = menu.items
    let rowIndex = try #require(items.firstIndex(of: item))
    try #require(rowIndex + 2 < items.count)
    #expect(items[rowIndex + 1].isSeparatorItem)
    #expect(items[rowIndex + 2].title == "Recently Blocked...")
  }

  @Test("A permission request names the browser and offers the permission action")
  func permissionRequestNamesBrowser() throws {
    var fixture = MenuFixture()
    fixture.browserTabStatus = .permissionNeeded(.safari)
    let item = try #require(fixture.buildMenu().items.first { $0.title.hasPrefix("Safari Detected") })

    #expect(
      MenuRenderer.renderRow(item)
        == "Safari Detected. Enable Permission…  rep=safari  action=enableBrowserPermissionAction:"
    )
  }

  @Test(
    "A denied permission names the browser and the Settings pane",
    arguments: PermissionDeniedCase.allCases
  )
  func deniedPermissionNamesBrowserAndSettingsPane(testCase: PermissionDeniedCase) throws {
    var fixture = MenuFixture()
    fixture.browserTabStatus = testCase.status
    let item = try #require(fixture.buildMenu().items.first { $0.title.contains("Permission Denied") })

    #expect(MenuRenderer.renderRow(item) == testCase.expectedRow)
  }

  @Test("A missing tab URL shows a disabled row")
  func missingTabURLShowsDisabledRow() throws {
    var fixture = MenuFixture()
    fixture.browserTabStatus = .noURL(.safari)
    let item = try #require(fixture.buildMenu().items.first { $0.title == "Could not get tab URL" })

    #expect(MenuRenderer.renderRow(item) == "Could not get tab URL  disabled")
  }

  @Test("The per-domain submenu keeps the original www hostname")
  func perDomainSubmenuKeepsOriginalHostname() throws {
    var fixture = MenuFixture()
    fixture.browserTabStatus = .url(.safari, "www.example.com")
    let menu = fixture.buildMenu()
    let item = try #require(menu.item(withTitle: "Unblock example.com"))
    let submenu = try #require(item.submenu)
    let scoper = try #require(submenu.delegate as? DurationShortcutScoper)

    withExtendedLifetime(fixture) {
      scoper.menuWillOpen(submenu)
      #expect(
        MenuRenderer.render(item) == """
          Unblock example.com  ▸
            10 seconds  ⌘1  rep={domain="www.example.com", duration=10.0, source=browserTab}  action=disableURLDurationAction:
            30 seconds  ⌘2  rep={domain="www.example.com", duration=30.0, source=browserTab}  action=disableURLDurationAction:
            5 minutes  ⌘3  rep={domain="www.example.com", duration=300.0, source=browserTab}  action=disableURLDurationAction:
            ---
            Add to allowlist  ⇧⌘A  rep={domain="www.example.com", duration=nil, source=browserTab}  action=addToAllowlistAction:
            Custom...  ⇧⌘C  rep={domain="www.example.com", duration=nil, source=browserTab}  action=disableURLWithCustomTime:
          """
      )
    }
  }

  @Test(
    "The title strips one case-insensitive www label",
    arguments: [
      ("WWW.Example.com", "Unblock Example.com", "Unblock Example.com  ▸"),
      ("www.", "Unblock www.", "Unblock www.  ▸")
    ]
  )
  func titleStripsOneWWWLabel(domain: String, title: String, expectedRow: String) throws {
    var fixture = MenuFixture()
    fixture.browserTabStatus = .url(.safari, domain)
    let item = try #require(fixture.buildMenu().items.first { $0.title == title })

    #expect(MenuRenderer.renderRow(item) == expectedRow)
  }

  @Test("The Unblock row is disabled when the only server is disconnected")
  func unblockDisabledWhenServerDisconnected() throws {
    var fixture = MenuFixture()
    fixture.browserTabStatus = .url(.safari, "example.com")
    fixture.connectionStatuses[MenuFixture.homeID] = .disconnected
    let item = try #require(fixture.buildMenu().item(withTitle: "Unblock example.com"))

    #expect(MenuRenderer.renderRow(item) == "Unblock example.com  disabled  ▸")
  }

  @Test("The Unblock row is disabled when the Mac is offline")
  func unblockDisabledWhenOffline() throws {
    var fixture = MenuFixture()
    fixture.browserTabStatus = .url(.safari, "example.com")
    fixture.isConnected = false
    let item = try #require(fixture.buildMenu().item(withTitle: "Unblock example.com"))

    #expect(MenuRenderer.renderRow(item) == "Unblock example.com  disabled  ▸")
  }

  @Test("The permission row stays enabled without servers")
  func permissionRowStaysEnabledWithoutServers() throws {
    var fixture = MenuFixture()
    fixture.servers = []
    fixture.connectionStatuses = [:]
    fixture.connectionStates = [:]
    fixture.blockingStatuses = [:]
    fixture.querySummaries = [:]
    fixture.browserTabStatus = .permissionNeeded(.safari)
    let item = try #require(fixture.buildMenu().items.first { $0.title.hasPrefix("Safari Detected") })

    #expect(
      MenuRenderer.renderRow(item)
        == "Safari Detected. Enable Permission…  rep=safari  action=enableBrowserPermissionAction:"
    )
  }
}

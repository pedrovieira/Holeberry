import AppKit
import HoleberryCore
import Testing

@MainActor
@Suite("Menu durations")
struct MenuDurationsTests {
  @Test("Duration rows have no shortcuts before their submenu opens")
  func durationRowsHaveNoShortcutsBeforeOpening() throws {
    let fixture = MenuFixture()
    let submenu = try blockingSubmenu(in: fixture.buildMenu())

    withExtendedLifetime(fixture) {
      #expect(
        MenuRenderer.render(submenu) == """
          10 seconds  rep=10.0  action=toggleDisableBlocking:
          30 seconds  rep=30.0  action=toggleDisableBlocking:
          5 minutes  rep=300.0  action=toggleDisableBlocking:
          ---
          Indefinitely  action=toggleDisableBlocking:
          Custom...  action=disableCustomDuration:
          """
      )
    }
  }

  @Test("Opening the blocking submenu applies the default shortcuts")
  func openingBlockingSubmenuAppliesDefaultShortcuts() throws {
    let fixture = MenuFixture()
    let submenu = try blockingSubmenu(in: fixture.buildMenu())

    try withExtendedLifetime(fixture) {
      _ = try openSubmenu(submenu)
      #expect(
        MenuRenderer.render(submenu) == """
          10 seconds  ⌘1  rep=10.0  action=toggleDisableBlocking:
          30 seconds  ⌘2  rep=30.0  action=toggleDisableBlocking:
          5 minutes  ⌘3  rep=300.0  action=toggleDisableBlocking:
          ---
          Indefinitely  ⇧⌘A  action=toggleDisableBlocking:
          Custom...  ⇧⌘C  action=disableCustomDuration:
          """
      )
    }
  }

  @Test("Ten durations use Command-1 through Command-0")
  func tenDurationsUseNumberShortcuts() throws {
    var fixture = MenuFixture()
    fixture.durations = (1...10).map { UnblockDurationEntry(seconds: TimeInterval($0)) }
    let submenu = try blockingSubmenu(in: fixture.buildMenu())

    try withExtendedLifetime(fixture) {
      _ = try openSubmenu(submenu)
      #expect(
        MenuRenderer.render(submenu) == """
          1 second  ⌘1  rep=1.0  action=toggleDisableBlocking:
          2 seconds  ⌘2  rep=2.0  action=toggleDisableBlocking:
          3 seconds  ⌘3  rep=3.0  action=toggleDisableBlocking:
          4 seconds  ⌘4  rep=4.0  action=toggleDisableBlocking:
          5 seconds  ⌘5  rep=5.0  action=toggleDisableBlocking:
          6 seconds  ⌘6  rep=6.0  action=toggleDisableBlocking:
          7 seconds  ⌘7  rep=7.0  action=toggleDisableBlocking:
          8 seconds  ⌘8  rep=8.0  action=toggleDisableBlocking:
          9 seconds  ⌘9  rep=9.0  action=toggleDisableBlocking:
          10 seconds  ⌘0  rep=10.0  action=toggleDisableBlocking:
          ---
          Indefinitely  ⇧⌘A  action=toggleDisableBlocking:
          Custom...  ⇧⌘C  action=disableCustomDuration:
          """
      )
    }
  }

  @Test("An empty duration list keeps the no-timer and custom rows")
  func emptyDurationListKeepsNoTimerAndCustomRows() throws {
    var fixture = MenuFixture()
    fixture.durations = []
    let submenu = try blockingSubmenu(in: fixture.buildMenu())

    try withExtendedLifetime(fixture) {
      _ = try openSubmenu(submenu)
      #expect(
        MenuRenderer.render(submenu) == """
          ---
          Indefinitely  ⇧⌘A  action=toggleDisableBlocking:
          Custom...  ⇧⌘C  action=disableCustomDuration:
          """
      )
    }
  }

  @Test("Custom durations format as hours, minutes and seconds")
  func customDurationsFormatAsHoursMinutesAndSeconds() throws {
    var fixture = MenuFixture()
    fixture.durations = [90, 3_600, 3_661].map { UnblockDurationEntry(seconds: TimeInterval($0)) }
    let submenu = try blockingSubmenu(in: fixture.buildMenu())

    withExtendedLifetime(fixture) {
      #expect(
        MenuRenderer.render(submenu) == """
          1 minute 30 seconds  rep=90.0  action=toggleDisableBlocking:
          1 hour  rep=3600.0  action=toggleDisableBlocking:
          1 hour 1 minute 1 second  rep=3661.0  action=toggleDisableBlocking:
          ---
          Indefinitely  action=toggleDisableBlocking:
          Custom...  action=disableCustomDuration:
          """
      )
    }
  }

  @Test("Configured durations reach the browser tab unblock submenu")
  func configuredDurationsReachBrowserTabSubmenu() throws {
    var fixture = MenuFixture()
    fixture.browserTabStatus = .url(.safari, "example.com")
    fixture.durations = [3_600, 90].map { UnblockDurationEntry(seconds: TimeInterval($0)) }
    let menu = fixture.buildMenu()
    let submenu = try #require(menu.item(withTitle: "Unblock example.com")?.submenu)

    try withExtendedLifetime(fixture) {
      _ = try openSubmenu(submenu)
      #expect(
        MenuRenderer.render(submenu) == """
          1 hour  ⌘1  rep={domain="example.com", duration=3600.0, source=browserTab}  action=disableURLDurationAction:
          1 minute 30 seconds  ⌘2  rep={domain="example.com", duration=90.0, source=browserTab}  action=disableURLDurationAction:
          ---
          Add to allowlist  ⇧⌘A  rep={domain="example.com", duration=nil, source=browserTab}  action=addToAllowlistAction:
          Custom...  ⇧⌘C  rep={domain="example.com", duration=nil, source=browserTab}  action=disableURLWithCustomTime:
          """
      )
    }
  }

  @Test("Opening a second submenu clears the first, and closing clears the second")
  func openingSecondSubmenuClearsTheFirst() throws {
    var fixture = MenuFixture()
    fixture.browserTabStatus = .url(.safari, "example.com")
    let menu = fixture.buildMenu()
    let blocking = try blockingSubmenu(in: menu)
    let domain = try #require(menu.item(withTitle: "Unblock example.com")?.submenu)
    let scoper = try #require(blocking.delegate as? DurationShortcutScoper)

    try #require(domain.delegate === scoper)
    withExtendedLifetime(fixture) {
      scoper.menuWillOpen(blocking)
      #expect(
        MenuRenderer.render(blocking) == """
          10 seconds  ⌘1  rep=10.0  action=toggleDisableBlocking:
          30 seconds  ⌘2  rep=30.0  action=toggleDisableBlocking:
          5 minutes  ⌘3  rep=300.0  action=toggleDisableBlocking:
          ---
          Indefinitely  ⇧⌘A  action=toggleDisableBlocking:
          Custom...  ⇧⌘C  action=disableCustomDuration:
          """
      )

      scoper.menuWillOpen(domain)
      #expect(
        MenuRenderer.render(blocking) == """
          10 seconds  rep=10.0  action=toggleDisableBlocking:
          30 seconds  rep=30.0  action=toggleDisableBlocking:
          5 minutes  rep=300.0  action=toggleDisableBlocking:
          ---
          Indefinitely  action=toggleDisableBlocking:
          Custom...  action=disableCustomDuration:
          """
      )
      #expect(
        MenuRenderer.render(domain) == """
          10 seconds  ⌘1  rep={domain="example.com", duration=10.0, source=browserTab}  action=disableURLDurationAction:
          30 seconds  ⌘2  rep={domain="example.com", duration=30.0, source=browserTab}  action=disableURLDurationAction:
          5 minutes  ⌘3  rep={domain="example.com", duration=300.0, source=browserTab}  action=disableURLDurationAction:
          ---
          Add to allowlist  ⇧⌘A  rep={domain="example.com", duration=nil, source=browserTab}  action=addToAllowlistAction:
          Custom...  ⇧⌘C  rep={domain="example.com", duration=nil, source=browserTab}  action=disableURLWithCustomTime:
          """
      )

      scoper.menuDidClose(domain)
      #expect(
        MenuRenderer.render(domain) == """
          10 seconds  rep={domain="example.com", duration=10.0, source=browserTab}  action=disableURLDurationAction:
          30 seconds  rep={domain="example.com", duration=30.0, source=browserTab}  action=disableURLDurationAction:
          5 minutes  rep={domain="example.com", duration=300.0, source=browserTab}  action=disableURLDurationAction:
          ---
          Add to allowlist  rep={domain="example.com", duration=nil, source=browserTab}  action=addToAllowlistAction:
          Custom...  rep={domain="example.com", duration=nil, source=browserTab}  action=disableURLWithCustomTime:
          """
      )
    }
  }

  @Test("The per-domain submenu carries DomainMenuAction payloads and shortcuts")
  func perDomainSubmenuCarriesDomainMenuActions() throws {
    var fixture = MenuFixture()
    fixture.browserTabStatus = .url(.safari, "example.com")
    let menu = fixture.buildMenu()
    let domain = try #require(menu.item(withTitle: "Unblock example.com")?.submenu)

    try withExtendedLifetime(fixture) {
      _ = try openSubmenu(domain)
      #expect(
        MenuRenderer.render(domain) == """
          10 seconds  ⌘1  rep={domain="example.com", duration=10.0, source=browserTab}  action=disableURLDurationAction:
          30 seconds  ⌘2  rep={domain="example.com", duration=30.0, source=browserTab}  action=disableURLDurationAction:
          5 minutes  ⌘3  rep={domain="example.com", duration=300.0, source=browserTab}  action=disableURLDurationAction:
          ---
          Add to allowlist  ⇧⌘A  rep={domain="example.com", duration=nil, source=browserTab}  action=addToAllowlistAction:
          Custom...  ⇧⌘C  rep={domain="example.com", duration=nil, source=browserTab}  action=disableURLWithCustomTime:
          """
      )
    }
  }

  private func blockingSubmenu(in menu: NSMenu) throws -> NSMenu {
    try #require(menu.item(withTitle: "Disable Blocking")?.submenu)
  }

  private func openSubmenu(_ submenu: NSMenu) throws -> DurationShortcutScoper {
    let scoper = try #require(submenu.delegate as? DurationShortcutScoper)
    scoper.menuWillOpen(submenu)
    return scoper
  }
}

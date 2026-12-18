import Defaults
import Foundation
import HoleberryCoreTestSupport
import Testing

@testable import HoleberryCore

@Suite("Browser Unblock Settings")
struct BrowserUnblockSettingsTests {
  @Test func activeWithDefaults() {
    let suite = TestDefaults.makeSuite()
    #expect(BrowserUnblockSettings.isQueryHistoryCheckActive(suite: suite) == true)
  }

  @Test func activeWhenBrowserTabUnblockingOnAndHistoryCheckDefault() {
    let suite = TestDefaults.makeSuite()
    Defaults[.browserTabUnblockEnabled(suite: suite)] = true
    #expect(BrowserUnblockSettings.isQueryHistoryCheckActive(suite: suite))
  }

  @Test func inactiveWhenHistoryCheckOff() {
    let suite = TestDefaults.makeSuite()
    Defaults[.browserTabUnblockEnabled(suite: suite)] = true
    Defaults[.checkQueryHistoryBeforeUnblock(suite: suite)] = false
    #expect(BrowserUnblockSettings.isQueryHistoryCheckActive(suite: suite) == false)
  }

  @Test func inactiveWhenBrowserTabUnblockingOff() {
    let suite = TestDefaults.makeSuite()
    Defaults[.browserTabUnblockEnabled(suite: suite)] = false
    Defaults[.checkQueryHistoryBeforeUnblock(suite: suite)] = true
    #expect(BrowserUnblockSettings.isQueryHistoryCheckActive(suite: suite) == false)
  }
}

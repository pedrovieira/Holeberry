import Defaults
import HoleberryCoreTestSupport
import Testing

@testable import HoleberryCore

@Suite("Defaults keys")
struct DefaultsKeysTests {
  @Test("check query history before unblock defaults to true")
  func checkQueryHistoryBeforeUnblockDefaultsToTrue() {
    let suite = TestDefaults.makeSuite()
    #expect(Defaults[.checkQueryHistoryBeforeUnblock(suite: suite)])
  }

  @Test("browser tab unblocking defaults to true")
  func browserTabUnblockEnabledDefaultsToTrue() {
    let suite = TestDefaults.makeSuite()
    #expect(Defaults[.browserTabUnblockEnabled(suite: suite)])
  }

  @Test("stored browser tab unblocking choice overrides the default")
  func storedBrowserTabUnblockChoiceOverridesDefault() {
    let suite = TestDefaults.makeSuite()
    suite.set(false, forKey: "browserTabUnblockEnabled")
    #expect(Defaults[.browserTabUnblockEnabled(suite: suite)] == false)
  }
}

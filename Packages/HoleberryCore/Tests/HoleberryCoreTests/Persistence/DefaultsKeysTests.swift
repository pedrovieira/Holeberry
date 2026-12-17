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
}

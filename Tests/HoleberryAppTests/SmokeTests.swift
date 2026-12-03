import Foundation
import HoleberryCoreTestSupport
import Testing

@Suite("App test bundle smoke")
@MainActor
struct SmokeTests {
  @Test func durationShortcutMapsIndexToKeyEquivalent() {
    #expect(DurationMenuShortcut.duration(at: 0)?.keyEquivalent == "1")
    #expect(DurationMenuShortcut.duration(at: 9)?.keyEquivalent == "0")
    #expect(DurationMenuShortcut.duration(at: 10) == nil)
    #expect(DurationMenuShortcut.noTimer.keyEquivalent == "a")
  }

  @Test func sharedTestSupportLinks() {
    #expect(TestDefaults.makeSuite().string(forKey: "holeberry.smoke") == nil)
  }

  @Test func schemePinsTestEnvironment() {
    // Foundation on macOS reports TZ=UTC as the "GMT" zone identifier.
    #expect(TimeZone.current.identifier == "GMT")
    #expect(TimeZone.current.secondsFromGMT() == 0)
    #expect(Locale.current.language.languageCode?.identifier == "en")
    #expect(Locale.current.region?.identifier == "US")
  }
}

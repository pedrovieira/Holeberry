import Foundation
import Testing

@Suite("Settings links")
struct SettingsLinksTests {
  @Test("supported browsers URL follows the release version")
  func supportedBrowsersURL() {
    #expect(
      SettingsLinks.supportedBrowsersURL(releaseVersion: "1.2.3")?.absoluteString
        == "https://github.com/pedrovieira/Holeberry/blob/v1.2.3/docs/SUPPORTED-BROWSERS.md"
    )
    #expect(
      SettingsLinks.supportedBrowsersURL(releaseVersion: nil)?.absoluteString
        == "https://github.com/pedrovieira/Holeberry/blob/main/docs/SUPPORTED-BROWSERS.md"
    )
  }

  @Test("release notes URL exists only with a version")
  func releaseNotesURL() {
    #expect(
      SettingsLinks.releaseNotesURL(releaseVersion: "1.2.3")?.absoluteString
        == "https://github.com/pedrovieira/Holeberry/releases/tag/v1.2.3"
    )
    #expect(SettingsLinks.releaseNotesURL(releaseVersion: nil) == nil)
  }

  @Test("notification settings URL includes the bundle id when present")
  func notificationSettingsURL() {
    #expect(
      SettingsLinks.notificationSettingsURL(bundleIdentifier: "x.y")?.absoluteString
        == "x-apple.systempreferences:com.apple.Notifications-Settings.extension?id=x.y"
    )
    #expect(
      SettingsLinks.notificationSettingsURL(bundleIdentifier: nil)?.absoluteString
        == "x-apple.systempreferences:com.apple.Notifications-Settings.extension"
    )
  }
}

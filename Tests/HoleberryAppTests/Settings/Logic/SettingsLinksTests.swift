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

  @Test("command line and skill reference URLs follow the release version")
  func agentReferenceURLs() {
    #expect(
      SettingsLinks.commandLineReferenceURL(releaseVersion: "1.7.0")?.absoluteString
        == "https://github.com/pedrovieira/Holeberry/blob/v1.7.0/docs/CLI-REFERENCE.md"
    )
    #expect(
      SettingsLinks.commandLineReferenceURL(releaseVersion: nil)?.absoluteString
        == "https://github.com/pedrovieira/Holeberry/blob/main/docs/CLI-REFERENCE.md"
    )
    #expect(
      SettingsLinks.skillReferenceURL(releaseVersion: "1.7.0")?.absoluteString
        == "https://github.com/pedrovieira/Holeberry/blob/v1.7.0/cli/skill/holeberry/SKILL.md"
    )
    #expect(
      SettingsLinks.skillReferenceURL(releaseVersion: nil)?.absoluteString
        == "https://github.com/pedrovieira/Holeberry/blob/main/cli/skill/holeberry/SKILL.md"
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

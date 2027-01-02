import Foundation

/// Links opened from the settings window.
enum SettingsLinks {
  /// URL of the full supported-browsers list on the tag matching the app's
  /// bundle version (e.g. `v1.0.2`). Falls back to `main` if the version is
  /// unavailable.
  static func supportedBrowsersURL(releaseVersion: String?) -> URL? {
    let ref = releaseVersion.map { "v\($0)" } ?? "main"
    return URL(
      string: "https://github.com/pedrovieira/Holeberry/blob/\(ref)/docs/SUPPORTED-BROWSERS.md"
    )
  }

  static func commandLineReferenceURL(releaseVersion: String?) -> URL? {
    let ref = releaseVersion.map { "v\($0)" } ?? "main"
    return URL(
      string: "https://github.com/pedrovieira/Holeberry/blob/\(ref)/docs/CLI-REFERENCE.md"
    )
  }

  static func skillReferenceURL(releaseVersion: String?) -> URL? {
    let ref = releaseVersion.map { "v\($0)" } ?? "main"
    return URL(
      string: "https://github.com/pedrovieira/Holeberry/blob/\(ref)/cli/skill/holeberry/SKILL.md"
    )
  }

  /// Release Notes for the exact version currently running (e.g.
  /// `.../releases/tag/v1.1.1`), so users on an older build see that build's
  /// notes rather than the latest release's.
  static func releaseNotesURL(releaseVersion: String?) -> URL? {
    guard let releaseVersion else { return nil }
    return URL(string: "https://github.com/pedrovieira/Holeberry/releases/tag/v\(releaseVersion)")
  }

  /// Deep-links to this app's row in System Settings > Notifications.
  /// The `?id=` query is undocumented but is what shipped apps use (e.g. Vienna);
  /// without a bundle id it falls back to the Notifications pane itself.
  static func notificationSettingsURL(bundleIdentifier: String?) -> URL? {
    var components = URLComponents()
    components.scheme = "x-apple.systempreferences"
    components.path = "com.apple.Notifications-Settings.extension"
    if let bundleIdentifier {
      components.queryItems = [URLQueryItem(name: "id", value: bundleIdentifier)]
    }
    return components.url
  }
}

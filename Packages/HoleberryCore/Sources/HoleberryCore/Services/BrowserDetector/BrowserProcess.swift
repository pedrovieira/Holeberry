import Foundation

/// One running browser process.
///
/// A profile manager runs each profile as its own process of the same app, so
/// two profiles of one browser are two processes with the same `browser` and
/// different process identifiers.
public struct BrowserProcess: Equatable, Sendable {
  public let browser: Browser
  public let application: RunningApplicationInfo

  /// Creates a browser process from running-application info, or returns `nil`
  /// when the bundle identifier is not a known browser.
  public init?(application: RunningApplicationInfo) {
    guard let browser = Browser(rawValue: application.bundleIdentifier) else { return nil }
    self.browser = browser
    self.application = application
  }

  public var processIdentifier: pid_t { application.processIdentifier }
  public var launchDate: Date? { application.launchDate }
}

/// The fields read from an activated or terminated application's `NSRunningApplication`.
public struct RunningApplicationInfo: Equatable, Sendable {
  public let bundleIdentifier: String
  public let processIdentifier: pid_t
  public let bundleURL: URL?
  public let launchDate: Date?

  public init(
    bundleIdentifier: String,
    processIdentifier: pid_t,
    bundleURL: URL?,
    launchDate: Date?
  ) {
    self.bundleIdentifier = bundleIdentifier
    self.processIdentifier = processIdentifier
    self.bundleURL = bundleURL
    self.launchDate = launchDate
  }
}

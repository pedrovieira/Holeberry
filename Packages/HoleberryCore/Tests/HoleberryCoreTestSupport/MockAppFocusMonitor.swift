import Foundation
import HoleberryCore

/// Configurable mock for `AppFocusMonitoring` that allows setting `lastSeenBrowser` directly.
@MainActor
public final class MockAppFocusMonitor: AppFocusMonitoring {
  public var lastSeenBrowser: Browser?

  public init() {}
}

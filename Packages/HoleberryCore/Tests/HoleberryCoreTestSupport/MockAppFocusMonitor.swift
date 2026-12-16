import Foundation
import HoleberryCore

/// Configurable mock for `AppFocusMonitoring` that allows setting `lastSeenProcess` directly.
@MainActor
public final class MockAppFocusMonitor: AppFocusMonitoring {
  public var lastSeenProcess: BrowserProcess?

  public init() {}
}

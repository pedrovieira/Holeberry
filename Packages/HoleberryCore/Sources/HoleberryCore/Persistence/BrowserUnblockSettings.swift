import Defaults
import Foundation

/// Combined settings that govern browser tab unblocking.
public enum BrowserUnblockSettings {
  /// The query history check applies only when browser tab unblocking is on.
  public static func isQueryHistoryCheckActive(suite: UserDefaults = .standard) -> Bool {
    Defaults[.browserTabUnblockEnabled(suite: suite)]
      && Defaults[.checkQueryHistoryBeforeUnblock(suite: suite)]
  }
}

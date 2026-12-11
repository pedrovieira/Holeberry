import Defaults
import Foundation

extension UserNotificationKind {
  /// Whether the notification toggles allow this kind. Failures are always
  /// on; the three quiet outcomes have a toggle each.
  func isEnabled(in defaultsSuite: UserDefaults) -> Bool {
    switch self {
    case .shortcutError:
      // Always on — failures should never go unnoticed. A settings toggle
      // can be added later if desired.
      return true
    case .unblockEnded:
      return Defaults[.notifyWhenUnblockEnds(suite: defaultsSuite)]
    case .domainUnblockEnded:
      return Defaults[.notifyWhenDomainUnblockEnds(suite: defaultsSuite)]
    case .gravityUpdatePartiallyCompleted, .gravityUpdateFailedAll:
      // Always on — failures should never go unnoticed.
      return true
    case .gravityUpdateCompleted:
      return Defaults[.notifyGravityUpdateCompleted(suite: defaultsSuite)]
    case .unblockFailed, .domainAlreadyAllowlisted:
      // Always on — explain when a user's request did not add an entry.
      return true
    case .updateAvailable:
      // No dedicated toggle; the reminder only fires while the person keeps
      // automatic update checks on (gated in GentleUpdateReminderDelegate).
      return true
    }
  }
}

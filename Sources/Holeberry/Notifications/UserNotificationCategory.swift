import Foundation

/// The `categoryIdentifier` the delegate switches on for presentation and
/// click actions.
enum UserNotificationCategory: String, Equatable {
  case shortcutError = "SHORTCUT_ERROR"
  case unblockEnded = "UNBLOCK_ENDED"
  case domainUnblockEnded = "DOMAIN_UNBLOCK_ENDED"
  case gravityError = "GRAVITY_ERROR"
  case gravityCompleted = "GRAVITY_COMPLETED"
  case unblockFailure = "UNBLOCK_FAILURE"
  case domainUnblockNoOp = "DOMAIN_UNBLOCK_NO_OP"
  case updateAvailable = "UPDATE_AVAILABLE"

  /// Stable id so a newer update reminder replaces the stale banner instead of
  /// stacking; `withdrawUpdateReminder()` reuses it.
  static let updateAvailableIdentifier = "update-available"

  init(kind: UserNotificationKind) {
    switch kind {
    case .shortcutError: self = .shortcutError
    case .unblockEnded: self = .unblockEnded
    case .domainUnblockEnded: self = .domainUnblockEnded
    case .gravityUpdatePartiallyCompleted, .gravityUpdateFailedAll: self = .gravityError
    case .gravityUpdateCompleted: self = .gravityCompleted
    case .unblockFailed: self = .unblockFailure
    case .domainAlreadyAllowlisted: self = .domainUnblockNoOp
    case .updateAvailable: self = .updateAvailable
    }
  }

  /// A fresh UUID for stacking banners; the update reminder keeps one stable id.
  func requestIdentifier(uuid: UUID = UUID()) -> String {
    switch self {
    case .shortcutError: return "shortcut-error-\(uuid.uuidString)"
    case .unblockEnded: return "unblock-ended-\(uuid.uuidString)"
    case .domainUnblockEnded: return "domain-unblock-ended-\(uuid.uuidString)"
    case .gravityError: return "gravity-error-\(uuid.uuidString)"
    case .gravityCompleted: return "gravity-completed-\(uuid.uuidString)"
    case .unblockFailure: return "unblock-failed-\(uuid.uuidString)"
    case .domainUnblockNoOp: return "domain-unblock-no-op-\(uuid.uuidString)"
    case .updateAvailable: return Self.updateAvailableIdentifier
    }
  }
}

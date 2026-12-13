import Foundation

/// What a click on a notification should do.
enum NotificationClickAction: Equatable {
  case openSettings
  case openUpdateAlert
  case none

  /// A shortcut failure opens settings; an update reminder opens the update
  /// alert only for the default (banner) action.
  init(categoryIdentifier: String, isDefaultAction: Bool) {
    switch UserNotificationCategory(rawValue: categoryIdentifier) {
    case .shortcutError?:
      self = .openSettings
    case .updateAvailable?:
      self = isDefaultAction ? .openUpdateAlert : .none
    default:
      self = .none
    }
  }
}

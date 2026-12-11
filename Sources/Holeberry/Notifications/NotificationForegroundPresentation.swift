import Foundation

/// What a foreground notification should show.
enum NotificationForegroundPresentation: Equatable {
  case bannerAndSound
  case bannerOnly

  /// An action the user triggered failed — alert them; informational banners
  /// stay quiet.
  init(categoryIdentifier: String) {
    switch UserNotificationCategory(rawValue: categoryIdentifier) {
    case .shortcutError?, .gravityError?, .unblockFailure?:
      self = .bannerAndSound
    default:
      self = .bannerOnly
    }
  }
}

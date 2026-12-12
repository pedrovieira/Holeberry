import Foundation
import UserNotifications

/// What a foreground notification should show.
enum NotificationForegroundPresentation: Equatable {
  case bannerAndSound
  case bannerOnly

  /// The system presentation flags for this decision.
  var presentationOptions: UNNotificationPresentationOptions {
    switch self {
    case .bannerAndSound:
      return [.banner, .sound]
    case .bannerOnly:
      return [.banner]
    }
  }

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

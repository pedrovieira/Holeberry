import HoleberryCore
import OSLog
import UserNotifications

/// Whether Holeberry can present notifications, from the settings view's
/// perspective. Keeps `UNAuthorizationStatus` out of the UI layer.
enum NotificationPermissionStatus: Equatable {
  case authorized
  case notAllowed
}

/// The single owner of `UNUserNotificationCenter` in the app.
///
/// Every notification goes through `schedule(_:)` — including the settings
/// gating, copy, category, identifier, and sound. It also owns the delegate
/// (foreground presentation per category, click actions) and the
/// authorization request, so no other component needs to know about
/// `UserNotifications` at all.
@MainActor
final class NotificationCoordinator: NSObject {
  private let defaultsSuite: UserDefaults
  private let center: any UserNotificationCenterProtocol
  private let openSettings: () -> Void
  private let openUpdateAlert: () -> Void
  private let logger = Logger(subsystem: Logger.appSubsystem, category: "notifications")

  init(
    defaultsSuite: UserDefaults = .standard,
    center: any UserNotificationCenterProtocol,
    openSettings: @escaping () -> Void,
    openUpdateAlert: @escaping () -> Void
  ) {
    self.defaultsSuite = defaultsSuite
    self.center = center
    self.openSettings = openSettings
    self.openUpdateAlert = openUpdateAlert
    super.init()
    // This coordinator is the app's only UNUserNotificationCenterDelegate.
    center.delegate = self
  }

  // MARK: - Scheduling

  /// Builds and posts the system notification for `kind`, unless its settings
  /// toggle is off. Safe to call when authorization is missing — the system
  /// silently drops the request and nothing crashes.
  func schedule(_ kind: UserNotificationKind) {
    guard kind.isEnabled(in: defaultsSuite) else { return }

    let copy = UserNotificationContent(kind: kind)
    let content = UNMutableNotificationContent()
    content.title = copy.title
    if let subtitle = copy.subtitle {
      content.subtitle = subtitle
    }
    content.body = copy.body
    if copy.playsSound {
      content.sound = .default
    }
    content.categoryIdentifier = UserNotificationCategory(kind: kind).rawValue

    let request = UNNotificationRequest(
      identifier: UserNotificationCategory(kind: kind).requestIdentifier(),
      content: content,
      trigger: nil
    )
    let logger = self.logger
    center.add(request) { error in
      if let error {
        logger.warning(
          "Failed to deliver notification: \(error.localizedDescription, privacy: .public)"
        )
      }
    }
  }

  /// Removes a delivered or pending update reminder, e.g. once the update
  /// got the person's attention through another path (menu check, install).
  func withdrawUpdateReminder() {
    let identifiers = [UserNotificationCategory.updateAvailableIdentifier]
    center.removeDeliveredNotifications(withIdentifiers: identifiers)
    center.removePendingNotificationRequests(withIdentifiers: identifiers)
  }

  // MARK: - Notification clicks

  /// Routes a notification click to the matching app action, then always runs
  /// `completion` so the system releases the response.
  func handleNotificationResponse(
    categoryIdentifier: String,
    actionIdentifier: String,
    completion: () -> Void
  ) {
    let action = NotificationClickAction(
      categoryIdentifier: categoryIdentifier,
      isDefaultAction: actionIdentifier == UNNotificationDefaultActionIdentifier
    )
    switch action {
    case .openSettings:
      openSettings()
    case .openUpdateAlert:
      openUpdateAlert()
    case .none:
      break
    }
    completion()
  }

  // MARK: - Domain outcomes

  /// Reports no-ops separately for each server, including partial multi-server runs.
  func scheduleDomainUnblockNoOps(
    _ outcomes: [UUID: DomainUnblockOutcome],
    domain: String,
    labelFor: (UUID) -> String?
  ) {
    for kind in UserNotificationKind.domainNoOps(outcomes, domain: domain, labelFor: labelFor) {
      schedule(kind)
    }
  }

  // MARK: - Gravity outcomes

  /// Schedules one aggregated notification for a gravity run: a completion
  /// banner when every server succeeded, a partial banner naming the failed
  /// server when some did, and a failure banner when none did.
  func scheduleGravityOutcomeNotifications(
    _ outcomes: [UUID: GravityUpdateOutcome],
    labelFor: (UUID) -> String?
  ) {
    guard let kind = UserNotificationKind.gravityOutcome(outcomes, labelFor: labelFor) else { return }
    schedule(kind)
  }

  // MARK: - Authorization

  /// Asks for permission once, while the status is still undetermined.
  /// Callers decide when asking is appropriate (e.g. once a server exists).
  @discardableResult
  func requestAuthorizationIfNeeded() -> Task<Void, Never> {
    let center = self.center
    let logger = self.logger
    return Task {
      guard await center.authorizationStatus() == .notDetermined else { return }
      center.requestAuthorization(options: [.alert, .sound]) { _, error in
        if let error {
          logger.warning(
            "Notification authorization failed: \(error.localizedDescription, privacy: .public)"
          )
        }
      }
    }
  }

  func notificationPermissionStatus() async -> NotificationPermissionStatus {
    switch await center.authorizationStatus() {
    case .authorized: return .authorized
    default: return .notAllowed
    }
  }
}

// MARK: - UNUserNotificationCenterDelegate

extension NotificationCoordinator: @preconcurrency UNUserNotificationCenterDelegate {
  func userNotificationCenter(
    _ center: UNUserNotificationCenter,
    willPresent notification: UNNotification,
    withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void
  ) {
    let decision = NotificationForegroundPresentation(
      categoryIdentifier: notification.request.content.categoryIdentifier
    )
    completionHandler(decision.presentationOptions)
  }

  func userNotificationCenter(
    _ center: UNUserNotificationCenter,
    didReceive response: UNNotificationResponse,
    withCompletionHandler completionHandler: @escaping () -> Void
  ) {
    handleNotificationResponse(
      categoryIdentifier: response.notification.request.content.categoryIdentifier,
      actionIdentifier: response.actionIdentifier,
      completion: completionHandler
    )
  }
}

// MARK: - ServerError category

extension ServerError {
  /// Short category for the "Server … failed with …" notification subtext.
  var gravityErrorCategory: String {
    switch self {
    case .unauthorized, .invalidCredentials:
      return "authentication"
    case .network:
      return "network"
    case .server:
      return "server error"
    case .tlsUntrusted:
      return "untrusted certificate"
    case .invalidDomain:
      return "invalid domain"
    case .invalidServerURL:
      return "invalid server URL"
    case .decoding:
      return "response parsing"
    case .unexpectedResponse:
      return "unexpected response"
    case .totpRequired:
      return "2FA required"
    case .missingCredential:
      return "missing credential"
    case .rateLimited:
      return "rate limited"
    case .reauthenticationFailed:
      return "re-authentication failed"
    case .sessionLimitReached:
      return "session limit"
    case .unknown:
      return "unexpected error"
    case .unsupported:
      return "unsupported"
    }
  }
}

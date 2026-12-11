import UserNotifications

/// The slice of `UNUserNotificationCenter` the app uses.
///
/// `UNUserNotificationCenter.current()` usually traps outside an app bundle, so
/// tests inject a mock center instead of touching the system center.
@MainActor
protocol UserNotificationCenterProtocol: AnyObject {
  var delegate: (any UNUserNotificationCenterDelegate)? { get set }

  func add(
    _ request: UNNotificationRequest,
    completion: @escaping @Sendable ((any Error)?) -> Void
  )
  func removeDeliveredNotifications(withIdentifiers identifiers: [String])
  func removePendingNotificationRequests(withIdentifiers identifiers: [String])
  func authorizationStatus() async -> UNAuthorizationStatus
  func requestAuthorization(
    options: UNAuthorizationOptions,
    completion: @escaping @Sendable (Bool, (any Error)?) -> Void
  )
}

/// Forwards to the process-wide notification center. Production uses this;
/// tests use `MockUserNotificationCenter`.
@MainActor
final class LiveUserNotificationCenter: UserNotificationCenterProtocol {
  private var center: UNUserNotificationCenter { .current() }

  var delegate: (any UNUserNotificationCenterDelegate)? {
    get { center.delegate }
    set { center.delegate = newValue }
  }

  func add(
    _ request: UNNotificationRequest,
    completion: @escaping @Sendable ((any Error)?) -> Void
  ) {
    center.add(request, withCompletionHandler: completion)
  }

  func removeDeliveredNotifications(withIdentifiers identifiers: [String]) {
    center.removeDeliveredNotifications(withIdentifiers: identifiers)
  }

  func removePendingNotificationRequests(withIdentifiers identifiers: [String]) {
    center.removePendingNotificationRequests(withIdentifiers: identifiers)
  }

  func authorizationStatus() async -> UNAuthorizationStatus {
    await center.notificationSettings().authorizationStatus
  }

  func requestAuthorization(
    options: UNAuthorizationOptions,
    completion: @escaping @Sendable (Bool, (any Error)?) -> Void
  ) {
    center.requestAuthorization(options: options, completionHandler: completion)
  }
}

import Foundation
import HoleberryCoreTestSupport
import UserNotifications

/// Records what `NotificationCoordinator` asks the notification center to do,
/// without touching `UNUserNotificationCenter.current()`.
@MainActor
final class MockUserNotificationCenter: UserNotificationCenterProtocol {
  weak var delegate: (any UNUserNotificationCenterDelegate)?

  private(set) var addedRequests: [UNNotificationRequest] = []
  private(set) var removedDeliveredIdentifiers: [[String]] = []
  private(set) var removedPendingIdentifiers: [[String]] = []

  var addStub: Result<Void, any Error> = .success(())
  var configuredAuthorizationStatus: UNAuthorizationStatus = .authorized
  private(set) var authorizationStatusCallCount = 0
  var requestAuthorizationStub: Result<Bool, any Error> = .success(true)
  private(set) var requestAuthorizationCallCount = 0
  private(set) var requestAuthorizationLastArgs: UNAuthorizationOptions?

  var addCallCount: Int { addedRequests.count }

  func add(
    _ request: UNNotificationRequest,
    completion: @escaping @Sendable ((any Error)?) -> Void
  ) {
    addedRequests.append(request)
    switch addStub {
    case .success:
      completion(nil)
    case .failure(let error):
      completion(error)
    }
  }

  func removeDeliveredNotifications(withIdentifiers identifiers: [String]) {
    removedDeliveredIdentifiers.append(identifiers)
  }

  func removePendingNotificationRequests(withIdentifiers identifiers: [String]) {
    removedPendingIdentifiers.append(identifiers)
  }

  func authorizationStatus() async -> UNAuthorizationStatus {
    authorizationStatusCallCount += 1
    return configuredAuthorizationStatus
  }

  func requestAuthorization(
    options: UNAuthorizationOptions,
    completion: @escaping @Sendable (Bool, (any Error)?) -> Void
  ) {
    requestAuthorizationCallCount += 1
    requestAuthorizationLastArgs = options
    switch requestAuthorizationStub {
    case .success(let granted):
      completion(granted, nil)
    case .failure(let error):
      completion(false, error)
    }
  }
}

/// Builds a coordinator wired to `center` and an isolated defaults suite.
@MainActor
func makeNotificationCoordinator(
  center: MockUserNotificationCenter,
  defaultsSuite: UserDefaults = TestDefaults.makeSuite()
) -> NotificationCoordinator {
  let noop: () -> Void = {}
  return NotificationCoordinator(
    defaultsSuite: defaultsSuite,
    center: center,
    openSettings: noop,
    openUpdateAlert: noop
  )
}

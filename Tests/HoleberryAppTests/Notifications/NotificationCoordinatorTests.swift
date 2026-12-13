import Defaults
import Foundation
import HoleberryCore
import HoleberryCoreTestSupport
import Testing
import UserNotifications

@Suite("Notification coordinator")
@MainActor
struct NotificationCoordinatorTests {
  private struct NotificationTestError: Error {}

  private let center = MockUserNotificationCenter()
  private let suite = TestDefaults.makeSuite()

  private func makeCoordinator() -> NotificationCoordinator {
    makeNotificationCoordinator(center: center, defaultsSuite: suite)
  }

  private func setUnblockEndedEnabled(_ enabled: Bool) {
    Defaults[.notifyWhenUnblockEnds(suite: suite)] = enabled
  }

  private func setGravityCompletedEnabled(_ enabled: Bool) {
    Defaults[.notifyGravityUpdateCompleted(suite: suite)] = enabled
  }

  @Test("init installs the coordinator as the center delegate")
  func initSetsDelegate() {
    let coordinator = makeCoordinator()
    #expect((center.delegate as? NotificationCoordinator) === coordinator)
  }

  @Test("a settings click opens settings exactly once")
  func settingsClickOpensSettings() {
    var settingsCalls = 0
    var updateCalls = 0
    var completions = 0
    let coordinator = NotificationCoordinator(
      defaultsSuite: suite,
      center: center,
      openSettings: { settingsCalls += 1 },
      openUpdateAlert: { updateCalls += 1 }
    )

    coordinator.handleNotificationResponse(
      categoryIdentifier: UserNotificationCategory.shortcutError.rawValue,
      actionIdentifier: UNNotificationDefaultActionIdentifier
    ) {
      completions += 1
    }

    #expect(settingsCalls == 1)
    #expect(updateCalls == 0)
    #expect(completions == 1)
  }

  @Test("an update click opens the update alert exactly once")
  func updateClickOpensUpdateAlert() {
    var settingsCalls = 0
    var updateCalls = 0
    var completions = 0
    let coordinator = NotificationCoordinator(
      defaultsSuite: suite,
      center: center,
      openSettings: { settingsCalls += 1 },
      openUpdateAlert: { updateCalls += 1 }
    )

    coordinator.handleNotificationResponse(
      categoryIdentifier: UserNotificationCategory.updateAvailable.rawValue,
      actionIdentifier: UNNotificationDefaultActionIdentifier
    ) {
      completions += 1
    }

    #expect(settingsCalls == 0)
    #expect(updateCalls == 1)
    #expect(completions == 1)
  }

  @Test("other actions and unknown categories run nothing")
  func unmatchedClicksRunNothing() {
    var settingsCalls = 0
    var updateCalls = 0
    var completions = 0
    let coordinator = NotificationCoordinator(
      defaultsSuite: suite,
      center: center,
      openSettings: { settingsCalls += 1 },
      openUpdateAlert: { updateCalls += 1 }
    )

    coordinator.handleNotificationResponse(
      categoryIdentifier: UserNotificationCategory.updateAvailable.rawValue,
      actionIdentifier: "SOME_ACTION"
    ) {
      completions += 1
    }
    coordinator.handleNotificationResponse(
      categoryIdentifier: "UNKNOWN_CATEGORY",
      actionIdentifier: UNNotificationDefaultActionIdentifier
    ) {
      completions += 1
    }

    #expect(settingsCalls == 0)
    #expect(updateCalls == 0)
    #expect(completions == 2)
  }

  @Test("schedule posts one request with the expected id, category and copy")
  func schedulePostsRequest() throws {
    let coordinator = makeCoordinator()
    coordinator.schedule(.domainUnblockEnded(domain: "ads.example"))

    #expect(center.addCallCount == 1)
    let request = try #require(center.addedRequests.first)
    #expect(request.identifier.hasPrefix("domain-unblock-ended-"))
    #expect(UUID(uuidString: String(request.identifier.dropFirst("domain-unblock-ended-".count))) != nil)
    #expect(request.content.categoryIdentifier == "DOMAIN_UNBLOCK_ENDED")
    #expect(request.content.title == "Holeberry")
    #expect(request.content.body == "ads.example is blocked again.")
    #expect(request.trigger == nil)
  }

  @Test("a shortcut error plays a sound while failure kinds stay silent")
  func shortcutErrorPlaysSoundFailureKindsDoNot() throws {
    let coordinator = makeCoordinator()
    coordinator.schedule(.shortcutError(action: "enable", error: "boom"))
    coordinator.schedule(.domainUnblockEnded(domain: "a.com"))
    coordinator.schedule(.gravityUpdateFailedAll)
    coordinator.schedule(.unblockFailed(domain: "b.com", error: "timeout"))

    #expect(center.addCallCount == 4)
    let shortcut = try #require(
      center.addedRequests.first {
        $0.content.categoryIdentifier == "SHORTCUT_ERROR"
      }
    )
    let quiet = try #require(
      center.addedRequests.first {
        $0.content.categoryIdentifier == "DOMAIN_UNBLOCK_ENDED"
      }
    )
    let gravityError = try #require(
      center.addedRequests.first {
        $0.content.categoryIdentifier == "GRAVITY_ERROR"
      }
    )
    let unblockFailure = try #require(
      center.addedRequests.first {
        $0.content.categoryIdentifier == "UNBLOCK_FAILURE"
      }
    )
    #expect(shortcut.content.sound != nil)
    #expect(quiet.content.sound == nil)
    #expect(gravityError.content.sound == nil)
    #expect(unblockFailure.content.sound == nil)
  }

  @Test("a disabled toggle suppresses the request")
  func disabledToggleSuppressesRequest() {
    setUnblockEndedEnabled(false)
    let coordinator = makeCoordinator()
    coordinator.schedule(.unblockEnded(serverNames: []))

    #expect(center.addCallCount == 0)
  }

  @Test("the gate is read once; later toggle changes do not withdraw the banner")
  func laterToggleChangeDoesNotWithdraw() {
    setUnblockEndedEnabled(true)
    let coordinator = makeCoordinator()
    coordinator.schedule(.unblockEnded(serverNames: []))
    setUnblockEndedEnabled(false)

    #expect(center.addCallCount == 1)
    #expect(center.removedDeliveredIdentifiers.isEmpty)
    #expect(center.removedPendingIdentifiers.isEmpty)
  }

  @Test("a delivery error does not crash or retry")
  func deliveryErrorDoesNotRetry() {
    center.addStub = .failure(NotificationTestError())
    let coordinator = makeCoordinator()
    coordinator.schedule(.domainUnblockEnded(domain: "ads.example"))

    #expect(center.addCallCount == 1)
  }

  @Test("update reminders stack with the same stable identifier")
  func updateRemindersUseStableIdentifier() {
    let coordinator = makeCoordinator()
    coordinator.schedule(.updateAvailable(version: "2.1.0"))
    coordinator.schedule(.updateAvailable(version: "2.1.0"))

    #expect(center.addCallCount == 2)
    #expect(center.addedRequests.allSatisfy { $0.identifier == "update-available" })
  }

  @Test("withdraw removes delivered and pending update reminders")
  func withdrawUpdateReminder() {
    let coordinator = makeCoordinator()
    coordinator.withdrawUpdateReminder()

    #expect(center.removedDeliveredIdentifiers == [["update-available"]])
    #expect(center.removedPendingIdentifiers == [["update-available"]])
  }

  @Test("empty gravity outcomes post nothing")
  func emptyGravityOutcomesPostNothing() {
    let coordinator = makeCoordinator()
    coordinator.scheduleGravityOutcomeNotifications([:]) { _ in nil }

    #expect(center.addCallCount == 0)
  }

  @Test("a partial gravity run posts one notification naming the failure")
  func partialGravityRunPostsOne() throws {
    let coordinator = makeCoordinator()
    let home = UUID()
    let office = UUID()
    coordinator.scheduleGravityOutcomeNotifications([home: .succeeded, office: .failed(.network("x"))]) {
      $0 == office ? "Office" : "Home"
    }

    #expect(center.addCallCount == 1)
    let request = try #require(center.addedRequests.first)
    #expect(request.content.body == "Gravity partially updated.")
    #expect(request.content.subtitle == "Server Office failed with network")
  }

  @Test("an enabled gravity-completed toggle posts one completion request")
  func gravityCompletionPostsOneRequest() throws {
    setGravityCompletedEnabled(true)
    let coordinator = makeCoordinator()
    let home = UUID()
    coordinator.scheduleGravityOutcomeNotifications([home: .succeeded]) { _ in "Home" }

    #expect(center.addCallCount == 1)
    let request = try #require(center.addedRequests.first)
    #expect(request.content.categoryIdentifier == "GRAVITY_COMPLETED")
    #expect(request.content.body == "Gravity updated.")
  }

  @Test("a disabled gravity-completed toggle suppresses success but not failure")
  func gravityCompletedToggleSuppressesSuccess() {
    setGravityCompletedEnabled(false)
    let coordinator = makeCoordinator()
    let home = UUID()
    coordinator.scheduleGravityOutcomeNotifications([home: .succeeded]) { _ in "Home" }
    #expect(center.addCallCount == 0)

    coordinator.scheduleGravityOutcomeNotifications([home: .failed(.network("x"))]) { _ in "Home" }
    #expect(center.addCallCount == 1)
  }

  @Test("domain no-ops post one notification per already-present server")
  func domainNoOpsPostPerServer() {
    let coordinator = makeCoordinator()
    let home = UUID()
    let office = UUID()
    let other = UUID()
    coordinator.scheduleDomainUnblockNoOps(
      [
        home: .alreadyPresent(enabled: true),
        office: .alreadyPresent(enabled: false),
        other: .added
      ],
      domain: "ads.example"
    ) { $0 == home ? "Home" : "Office" }

    #expect(center.addCallCount == 2)
    #expect(Set(center.addedRequests.map(\.identifier)).count == 2)
    #expect(
      center.addedRequests.allSatisfy { $0.content.categoryIdentifier == "DOMAIN_UNBLOCK_NO_OP" }
    )
    #expect(
      Set(center.addedRequests.map(\.content.body)) == [
        "ads.example is already allowlisted on Home.",
        "The allowlist entry for ads.example on Office is disabled. Enable it in Pi-hole."
      ]
    )
  }

  @Test("authorization is requested only while undetermined")
  func requestsAuthorizationWhileUndetermined() async {
    center.configuredAuthorizationStatus = .notDetermined
    let coordinator = makeCoordinator()
    await coordinator.requestAuthorizationIfNeeded().value

    #expect(center.requestAuthorizationCallCount == 1)
    #expect(center.requestAuthorizationLastArgs == [.alert, .sound])
  }

  @Test("resolved authorization statuses do not ask again")
  func resolvedStatusesDoNotAsk() async {
    for status in [UNAuthorizationStatus.authorized, .denied, .provisional] {
      let localCenter = MockUserNotificationCenter()
      localCenter.configuredAuthorizationStatus = status
      let coordinator = makeNotificationCoordinator(center: localCenter, defaultsSuite: suite)
      await coordinator.requestAuthorizationIfNeeded().value
      #expect(localCenter.authorizationStatusCallCount == 1)
      #expect(localCenter.requestAuthorizationCallCount == 0)
    }
  }

  @Test("an authorization request error does not crash")
  func authorizationErrorDoesNotCrash() async {
    center.configuredAuthorizationStatus = .notDetermined
    center.requestAuthorizationStub = .failure(NotificationTestError())
    let coordinator = makeCoordinator()
    await coordinator.requestAuthorizationIfNeeded().value

    #expect(center.requestAuthorizationCallCount == 1)
  }

  @Test("permission status maps authorized to authorized and everything else to notAllowed")
  func permissionStatusMapping() async {
    center.configuredAuthorizationStatus = .authorized
    #expect(await makeCoordinator().notificationPermissionStatus() == .authorized)

    for status in [UNAuthorizationStatus.denied, .notDetermined, .provisional] {
      center.configuredAuthorizationStatus = status
      #expect(await makeCoordinator().notificationPermissionStatus() == .notAllowed)
    }
  }
}

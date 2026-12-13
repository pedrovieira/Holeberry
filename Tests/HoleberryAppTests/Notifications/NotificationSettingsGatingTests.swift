import Defaults
import Foundation
import HoleberryCore
import HoleberryCoreTestSupport
import Testing

@Suite("Notification settings gating")
struct NotificationSettingsGatingTests {
  private let suite = TestDefaults.makeSuite()

  private var allKinds: [UserNotificationKind] {
    [
      .shortcutError(action: "disable", error: "timeout"),
      .unblockEnded(serverNames: []),
      .domainUnblockEnded(domain: "ads.example"),
      .gravityUpdateCompleted,
      .gravityUpdatePartiallyCompleted(failure: ("Home", "network")),
      .gravityUpdateFailedAll,
      .unblockFailed(domain: "ads.example", error: "timeout"),
      .domainAlreadyAllowlisted(domain: "ads.example", serverName: "Home", enabled: true),
      .updateAvailable(version: "2.1.0")
    ]
  }

  private func setToggles(unblock: Bool, domain: Bool, gravity: Bool) {
    Defaults[.notifyWhenUnblockEnds(suite: suite)] = unblock
    Defaults[.notifyWhenDomainUnblockEnds(suite: suite)] = domain
    Defaults[.notifyGravityUpdateCompleted(suite: suite)] = gravity
  }

  @Test("failure and request-outcome kinds ignore every toggle")
  func alwaysOnKindsIgnoreToggles() {
    setToggles(unblock: false, domain: false, gravity: false)
    let alwaysOn: [UserNotificationKind] = [
      .shortcutError(action: "disable", error: "timeout"),
      .gravityUpdatePartiallyCompleted(failure: ("Home", "network")),
      .gravityUpdateFailedAll,
      .unblockFailed(domain: "ads.example", error: "timeout"),
      .domainAlreadyAllowlisted(domain: "ads.example", serverName: "Home", enabled: true),
      .updateAvailable(version: "2.1.0")
    ]
    for kind in alwaysOn {
      #expect(kind.isEnabled(in: suite))
    }
  }

  @Test("unblock ended follows its toggle")
  func unblockEndedToggle() {
    setToggles(unblock: true, domain: true, gravity: true)
    #expect(UserNotificationKind.unblockEnded(serverNames: []).isEnabled(in: suite))
    setToggles(unblock: false, domain: true, gravity: true)
    #expect(!UserNotificationKind.unblockEnded(serverNames: []).isEnabled(in: suite))
  }

  @Test("domain unblock ended follows its toggle")
  func domainUnblockEndedToggle() {
    setToggles(unblock: true, domain: true, gravity: true)
    #expect(UserNotificationKind.domainUnblockEnded(domain: "ads.example").isEnabled(in: suite))
    setToggles(unblock: true, domain: false, gravity: true)
    #expect(!UserNotificationKind.domainUnblockEnded(domain: "ads.example").isEnabled(in: suite))
  }

  @Test("gravity completed follows its toggle")
  func gravityCompletedToggle() {
    setToggles(unblock: true, domain: true, gravity: true)
    #expect(UserNotificationKind.gravityUpdateCompleted.isEnabled(in: suite))
    setToggles(unblock: true, domain: true, gravity: false)
    #expect(!UserNotificationKind.gravityUpdateCompleted.isEnabled(in: suite))
  }

  @Test("a fresh suite enables everything")
  func freshSuiteEnablesEverything() {
    for kind in allKinds {
      #expect(kind.isEnabled(in: suite))
    }
  }

  struct ToggleState: Sendable {
    let unblock: Bool
    let domain: Bool
    let gravity: Bool
  }

  @Test(
    "each toggle gates only its own kind",
    arguments: [
      ToggleState(unblock: false, domain: true, gravity: true),
      ToggleState(unblock: true, domain: false, gravity: true),
      ToggleState(unblock: true, domain: true, gravity: false)
    ]
  )
  func togglesAreIndependent(_ toggles: ToggleState) {
    setToggles(unblock: toggles.unblock, domain: toggles.domain, gravity: toggles.gravity)

    #expect(UserNotificationKind.unblockEnded(serverNames: []).isEnabled(in: suite) == toggles.unblock)
    #expect(
      UserNotificationKind.domainUnblockEnded(domain: "ads.example").isEnabled(in: suite)
        == toggles.domain
    )
    #expect(UserNotificationKind.gravityUpdateCompleted.isEnabled(in: suite) == toggles.gravity)
  }
}

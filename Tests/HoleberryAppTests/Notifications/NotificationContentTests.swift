import Foundation
import HoleberryCore
import Testing

// Inventory rows 1-13: notification copy and sound.
@Suite("Notification content")
@MainActor
struct NotificationContentTests {
  @Test("shortcut error names the action and error")
  func shortcutError() {
    let content = UserNotificationContent(kind: .shortcutError(action: "disable", error: "timeout"))
    #expect(content.title == "Holeberry")
    #expect(content.subtitle == nil)
    #expect(content.body == "Failed to disable blocking: timeout")
    #expect(content.playsSound)
  }

  @Test("unblock ended without server names")
  func unblockEndedWithoutNames() {
    let content = UserNotificationContent(kind: .unblockEnded(serverNames: []))
    #expect(content.body == "Blocking is active again.")
    #expect(content.subtitle == nil)
    #expect(!content.playsSound)
  }

  @Test("unblock ended names every restored server")
  func unblockEndedWithNames() {
    let content = UserNotificationContent(kind: .unblockEnded(serverNames: ["Home", "Office"]))
    #expect(content.body == "Blocking is active again on Home, Office.")
  }

  @Test("domain unblock ended")
  func domainUnblockEnded() {
    let content = UserNotificationContent(kind: .domainUnblockEnded(domain: "ads.example"))
    #expect(content.body == "ads.example is blocked again.")
  }

  @Test("gravity completed")
  func gravityCompleted() {
    let content = UserNotificationContent(kind: .gravityUpdateCompleted)
    #expect(content.body == "Gravity updated.")
  }

  @Test("gravity partial names the server and failure category")
  func gravityPartial() {
    let content = UserNotificationContent(
      kind: .gravityUpdatePartiallyCompleted(failure: ("Home", "network"))
    )
    #expect(content.body == "Gravity partially updated.")
    #expect(content.subtitle == "Server Home failed with network")
  }

  @Test("gravity failed on every server")
  func gravityFailedAll() {
    let content = UserNotificationContent(kind: .gravityUpdateFailedAll)
    #expect(content.body == "Gravity failed to update for all servers.")
    #expect(content.subtitle == "Check your servers' connectivity.")
  }

  @Test("unblock failure")
  func unblockFailed() {
    let content = UserNotificationContent(kind: .unblockFailed(domain: "ads.example", error: "timeout"))
    #expect(content.body == "Failed to unblock ads.example: timeout")
    #expect(content.subtitle == nil)
  }

  @Test("already allowlisted and enabled")
  func alreadyAllowlistedEnabled() {
    let content = UserNotificationContent(
      kind: .domainAlreadyAllowlisted(domain: "ads.example", serverName: "Home", enabled: true)
    )
    #expect(content.body == "ads.example is already allowlisted on Home.")
    #expect(content.subtitle == "No new unblock was applied.")
  }

  @Test("already allowlisted with unknown enabled state uses the enabled copy")
  func alreadyAllowlistedUnknownState() {
    let content = UserNotificationContent(
      kind: .domainAlreadyAllowlisted(domain: "ads.example", serverName: "Home", enabled: nil)
    )
    #expect(content.body == "ads.example is already allowlisted on Home.")
    #expect(content.subtitle == "No new unblock was applied.")
  }

  @Test("already allowlisted but disabled explains the disabled entry")
  func alreadyAllowlistedDisabled() {
    let content = UserNotificationContent(
      kind: .domainAlreadyAllowlisted(domain: "ads.example", serverName: "Home", enabled: false)
    )
    #expect(
      content.body
        == "The allowlist entry for ads.example on Home is disabled. Enable it in Pi-hole."
    )
    #expect(content.subtitle == "No new unblock was applied.")
  }

  @Test("update available")
  func updateAvailable() {
    let content = UserNotificationContent(kind: .updateAvailable(version: "2.1.0"))
    #expect(content.body == "Version 2.1.0 is available.")
  }

  @Test("only shortcut errors play a sound")
  func soundOnlyForShortcutErrors() {
    let kinds: [UserNotificationKind] = [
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
    for (index, kind) in kinds.enumerated() {
      #expect(UserNotificationContent(kind: kind).playsSound == (index == 0))
    }
  }
}

import Foundation
import HoleberryCore
import Testing

// Inventory rows 14-16: category and identifier mapping.
@Suite("Notification category and identifier")
@MainActor
struct NotificationCategoryIdentifierTests {
  @Test("category per kind")
  func categoryPerKind() {
    let cases: [(UserNotificationKind, String)] = [
      (.shortcutError(action: "disable", error: "timeout"), "SHORTCUT_ERROR"),
      (.unblockEnded(serverNames: []), "UNBLOCK_ENDED"),
      (.domainUnblockEnded(domain: "ads.example"), "DOMAIN_UNBLOCK_ENDED"),
      (.gravityUpdateCompleted, "GRAVITY_COMPLETED"),
      (.gravityUpdatePartiallyCompleted(failure: ("Home", "network")), "GRAVITY_ERROR"),
      (.gravityUpdateFailedAll, "GRAVITY_ERROR"),
      (.unblockFailed(domain: "ads.example", error: "timeout"), "UNBLOCK_FAILURE"),
      (.domainAlreadyAllowlisted(domain: "ads.example", serverName: "Home", enabled: true), "DOMAIN_UNBLOCK_NO_OP"),
      (.updateAvailable(version: "2.1.0"), "UPDATE_AVAILABLE")
    ]
    for (kind, expected) in cases {
      #expect(UserNotificationCategory(kind: kind).rawValue == expected)
    }
  }

  @Test("identifier has the kind prefix and a fresh UUID")
  func identifierPrefixAndUniqueness() {
    let cases: [(UserNotificationKind, String)] = [
      (.shortcutError(action: "disable", error: "timeout"), "shortcut-error-"),
      (.unblockEnded(serverNames: []), "unblock-ended-"),
      (.domainUnblockEnded(domain: "ads.example"), "domain-unblock-ended-"),
      (.gravityUpdateCompleted, "gravity-completed-"),
      (.gravityUpdatePartiallyCompleted(failure: ("Home", "network")), "gravity-error-"),
      (.gravityUpdateFailedAll, "gravity-error-"),
      (.unblockFailed(domain: "ads.example", error: "timeout"), "unblock-failed-"),
      (.domainAlreadyAllowlisted(domain: "ads.example", serverName: "Home", enabled: true), "domain-unblock-no-op-")
    ]
    for (kind, prefix) in cases {
      let first = UserNotificationCategory(kind: kind).requestIdentifier()
      let second = UserNotificationCategory(kind: kind).requestIdentifier()
      #expect(first.hasPrefix(prefix))
      #expect(UUID(uuidString: String(first.dropFirst(prefix.count))) != nil)
      #expect(first != second)
    }
  }

  @Test("update reminder identifier is stable")
  func updateIdentifierIsStable() {
    let kind = UserNotificationKind.updateAvailable(version: "2.1.0")
    let first = UserNotificationCategory(kind: kind).requestIdentifier()
    let second = UserNotificationCategory(kind: kind).requestIdentifier()
    #expect(first == "update-available")
    #expect(second == "update-available")
  }
}

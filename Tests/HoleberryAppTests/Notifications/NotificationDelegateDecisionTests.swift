import Testing
import UserNotifications

@Suite("Notification delegate decisions")
struct NotificationDelegateDecisionTests {
  @Test("failure categories show a banner and play a sound")
  func foregroundFailureCategories() {
    for category in ["SHORTCUT_ERROR", "GRAVITY_ERROR", "UNBLOCK_FAILURE"] {
      #expect(NotificationForegroundPresentation(categoryIdentifier: category) == .bannerAndSound)
      #expect(
        NotificationForegroundPresentation(categoryIdentifier: category).presentationOptions
          == [.banner, .sound]
      )
    }
  }

  @Test("informational categories and unknown strings show a banner only")
  func foregroundInformationalCategories() {
    let categories = [
      "UNBLOCK_ENDED",
      "DOMAIN_UNBLOCK_ENDED",
      "GRAVITY_COMPLETED",
      "DOMAIN_UNBLOCK_NO_OP",
      "UPDATE_AVAILABLE",
      "NOT_A_REAL_CATEGORY"
    ]
    for category in categories {
      #expect(NotificationForegroundPresentation(categoryIdentifier: category) == .bannerOnly)
      #expect(
        NotificationForegroundPresentation(categoryIdentifier: category).presentationOptions
          == [.banner]
      )
    }
  }

  @Test("shortcut error click opens settings for any action")
  func shortcutErrorClick() {
    #expect(NotificationClickAction(categoryIdentifier: "SHORTCUT_ERROR", isDefaultAction: true) == .openSettings)
    #expect(NotificationClickAction(categoryIdentifier: "SHORTCUT_ERROR", isDefaultAction: false) == .openSettings)
  }

  @Test("update click opens the alert only for the default action")
  func updateClick() {
    #expect(NotificationClickAction(categoryIdentifier: "UPDATE_AVAILABLE", isDefaultAction: true) == .openUpdateAlert)
    #expect(NotificationClickAction(categoryIdentifier: "UPDATE_AVAILABLE", isDefaultAction: false) == .none)
  }

  @Test("other categories ignore clicks")
  func otherClicks() {
    for category in ["UNBLOCK_ENDED", "GRAVITY_ERROR", "GRAVITY_COMPLETED", "NOT_A_REAL_CATEGORY"] {
      #expect(NotificationClickAction(categoryIdentifier: category, isDefaultAction: true) == .none)
    }
  }
}

import Foundation
import HoleberryCore
import Testing

@Suite("Settings display names")
struct SettingsDisplayNameTests {
  @Test("gravity update cadence display names")
  func gravityUpdateCadenceDisplayName() {
    #expect(GravityUpdateCadence.every6Hours.displayName == "Every 6 hours")
    #expect(GravityUpdateCadence.every12Hours.displayName == "Every 12 hours")
    #expect(GravityUpdateCadence.daily.displayName == "Daily")
    #expect(GravityUpdateCadence.weekly.displayName == "Weekly")
    #expect(GravityUpdateCadence.never.displayName == "Never")
  }

  @Test("permission pane display names")
  func permissionSettingsPaneDisplayName() {
    #expect(PermissionSettingsPane.automation.displayName == "Automation")
    #expect(PermissionSettingsPane.filesAndFolders.displayName == "Files & Folders")
  }

  @Test("permission pane system settings URLs")
  func permissionSettingsPaneSystemSettingsURL() {
    #expect(
      PermissionSettingsPane.automation.systemSettingsURL?.absoluteString
        == "x-apple.systempreferences:com.apple.settings.PrivacySecurity.extension?Privacy_Automation"
    )
    #expect(
      PermissionSettingsPane.filesAndFolders.systemSettingsURL?.absoluteString
        == "x-apple.systempreferences:com.apple.settings.PrivacySecurity.extension?Privacy_AppContainer"
    )
  }
}

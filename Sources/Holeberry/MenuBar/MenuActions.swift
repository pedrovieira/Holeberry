import Foundation
import HoleberryCore

/// One per-domain menu choice: the domain and the chosen duration (nil =
/// permanent allowlist entry or custom duration).
struct DomainMenuAction {
  let domain: String
  let duration: TimeInterval?
}

/// Pure-data contract between `MenuBarController` and `MenuBuilder`:
/// every action the app menu can trigger, expressed as closures.
struct MenuActions {
  var openAppSettings: () -> Void
  var checkForUpdates: () -> Void

  /// `nil` duration = indefinitely.
  var disableBlocking: (TimeInterval?) -> Void
  var reEnableBlocking: () -> Void
  var triggerGravityUpdate: () -> Void

  var disableURL: (String, TimeInterval) -> Void
  var addToAllowlist: (String) -> Void

  var enableBrowserPermission: () -> Void

  /// Opens the System Settings pane that fixes the browser's permission state.
  var openBrowserPermissionSettings: (PermissionSettingsPane) -> Void
}

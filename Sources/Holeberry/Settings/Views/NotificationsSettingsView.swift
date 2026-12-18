import AppKit
import Defaults
import SwiftUI

/// Notifications settings: which unblock-end events should produce a local notification.
struct NotificationsSettingsView: View {
  @Default var notifyWhenUnblockEnds: Bool
  @Default var notifyWhenDomainUnblockEnds: Bool
  @Default var notifyGravityUpdateCompleted: Bool

  @State private var permissionStatus: NotificationPermissionStatus?

  private let notificationCoordinator: NotificationCoordinator

  init(
    defaultsSuite: UserDefaults = .standard,
    notificationCoordinator: NotificationCoordinator
  ) {
    _notifyWhenUnblockEnds = .init(.notifyWhenUnblockEnds(suite: defaultsSuite))
    _notifyWhenDomainUnblockEnds = .init(.notifyWhenDomainUnblockEnds(suite: defaultsSuite))
    _notifyGravityUpdateCompleted = .init(.notifyGravityUpdateCompleted(suite: defaultsSuite))
    self.notificationCoordinator = notificationCoordinator
  }

  var body: some View {
    Group {
      if permissionStatus == .notAllowed {
        Section {
          permissionBanner
        }
      }

      Section("Notifications") {
        Toggle("Notify when an unblock timer ends", isOn: $notifyWhenUnblockEnds)
        Toggle("Notify when a domain unblock timer ends", isOn: $notifyWhenDomainUnblockEnds)
        Toggle("Notify when an in-app Gravity update completes", isOn: $notifyGravityUpdateCompleted)
      }
    }
    .task {
      await refreshAuthorizationStatus()
    }
    .onReceive(NotificationCenter.default.publisher(for: NSWindow.didBecomeKeyNotification)) { notification in
      guard (notification.object as? NSWindow)?.identifier?.rawValue == "Settings" else { return }
      Task { await refreshAuthorizationStatus() }
    }
  }

  private var permissionBanner: some View {
    HStack(spacing: 8) {
      Image(systemName: "bell.slash.fill")
        .foregroundColor(.orange)
      Text("Notifications are turned off for Holeberry.")
        .font(.callout)
        .foregroundColor(.secondary)
      Spacer()
      Button("Open System Settings…") {
        openNotificationSettings()
      }
      .controlSize(.small)
    }
    .padding(.vertical, 2)
  }

  private func refreshAuthorizationStatus() async {
    permissionStatus = await notificationCoordinator.notificationPermissionStatus()
  }

  private func openNotificationSettings() {
    let url = SettingsLinks.notificationSettingsURL(bundleIdentifier: Bundle.main.bundleIdentifier)
    guard let url else { return }
    NSWorkspace.shared.open(url)
  }
}

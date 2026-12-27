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

      Section("Notify Me When") {
        Toggle("Blocking turns back on automatically", isOn: $notifyWhenUnblockEnds)
        Toggle("A site's temporary unblock ends", isOn: $notifyWhenDomainUnblockEnds)
        VStack(alignment: .leading) {
          Toggle("A Gravity update finishes", isOn: $notifyGravityUpdateCompleted)
          Text("You're always notified if an update fails.")
            .font(.callout)
            .foregroundColor(.secondary)
            .fixedSize(horizontal: false, vertical: true)
        }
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

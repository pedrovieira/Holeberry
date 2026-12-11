import Foundation

/// The user-visible content of a notification, independent of
/// `UserNotifications` so it can be asserted directly in tests.
struct UserNotificationContent: Equatable {
  let title: String
  let subtitle: String?
  let body: String
  let playsSound: Bool

  init(kind: UserNotificationKind) {
    let title = "Holeberry"
    let subtitle: String?
    let body: String
    var playsSound = false

    switch kind {
    case .shortcutError(let action, let error):
      body = "Failed to \(action) blocking: \(error)"
      subtitle = nil
      playsSound = true
    case .unblockEnded(let serverNames):
      body =
        serverNames.isEmpty
        ? "Blocking is active again."
        : "Blocking is active again on \(serverNames.joined(separator: ", "))."
      subtitle = nil
    case .domainUnblockEnded(let domain):
      body = "\(domain) is blocked again."
      subtitle = nil
    case .gravityUpdateCompleted:
      body = "Gravity updated."
      subtitle = nil
    case .gravityUpdatePartiallyCompleted(let failure):
      body = "Gravity partially updated."
      subtitle = "Server \(failure.serverName) failed with \(failure.category)"
    case .gravityUpdateFailedAll:
      body = "Gravity failed to update for all servers."
      subtitle = "Check your servers' connectivity."
    case .unblockFailed(let domain, let error):
      body = "Failed to unblock \(domain): \(error)"
      subtitle = nil
    case .domainAlreadyAllowlisted(let domain, let serverName, let enabled):
      body =
        enabled == false
        ? "The allowlist entry for \(domain) on \(serverName) is disabled. Enable it in Pi-hole."
        : "\(domain) is already allowlisted on \(serverName)."
      subtitle = "No new unblock was applied."
    case .updateAvailable(let version):
      body = "Version \(version) is available."
      subtitle = nil
    }

    self.title = title
    self.subtitle = subtitle
    self.body = body
    self.playsSound = playsSound
  }
}

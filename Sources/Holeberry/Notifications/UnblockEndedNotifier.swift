import Foundation
import HoleberryCore

/// Bridges core unblock-end events to `NotificationCoordinator`.
///
/// The global-unblock event arrives as a typed closure on `ServerStatusPoller`
/// (`onBlockingRestoredAutomatically`) — the poller is created in the composition root,
/// so it can be wired directly. The domain-unblock event arrives as a
/// `.domainUnblockExpired` NotificationCenter post, because the decorator that
/// posts it is created deep inside the server manager. Both become
/// notification kinds; all user-facing delivery — settings gating, copy,
/// categories — lives in `NotificationCoordinator`.
@MainActor
final class UnblockEndedNotifier {
  /// Server names shown in the "unblock ended" copy. A single instance needs no
  /// name; with several, only the restored ones are named, in server order, and
  /// an unknown label is dropped rather than replaced.
  nonisolated static func serverNames(
    servers: [ServerConfig],
    restoredIDs: Set<UUID>,
    labelFor: (UUID) -> String?
  ) -> [String] {
    guard servers.count > 1 else { return [] }
    return
      servers
      .filter { restoredIDs.contains($0.id) }
      .compactMap { labelFor($0.id) }
  }

  private let statusMonitor: ServerStatusPoller
  private let serverCatalog: any ServerCatalog
  private let notificationCoordinator: NotificationCoordinator
  private let notificationCenter: NotificationCenter
  private let now: () -> Date

  private var domainDedupe = DomainUnblockNotificationDedupe()

  /// `onDomainEventHandled` fires after each posted domain-expiry event is
  /// processed, including events with no usable domain. Tests use it to wait
  /// for processing instead of guessing at main-actor turns; production leaves
  /// it nil. The observer keeps it alive after the notifier is released.
  init(
    statusMonitor: ServerStatusPoller,
    serverCatalog: any ServerCatalog,
    notificationCoordinator: NotificationCoordinator,
    notificationCenter: NotificationCenter = .default,
    now: @escaping () -> Date,
    onDomainEventHandled: (@MainActor @Sendable () -> Void)? = nil
  ) {
    self.statusMonitor = statusMonitor
    self.serverCatalog = serverCatalog
    self.notificationCoordinator = notificationCoordinator
    self.notificationCenter = notificationCenter
    self.now = now

    statusMonitor.onBlockingRestoredAutomatically = { [weak self] serverIDs in
      self?.notifyUnblockEnded(serverIDs: serverIDs)
    }

    notificationCenter.addObserver(
      forName: .domainUnblockExpired,
      object: nil,
      queue: .main
    ) { [weak self] notification in
      let domain = notification.userInfo?[AppNotificationUserInfoKey.domain] as? String
      Task { @MainActor in
        if let domain {
          self?.notifyDomainUnblockEnded(domain: domain)
        }
        onDomainEventHandled?()
      }
    }
  }

  private func notifyUnblockEnded(serverIDs: Set<UUID>) {
    let names = Self.serverNames(
      servers: serverCatalog.servers,
      restoredIDs: serverIDs,
      labelFor: serverCatalog.displayLabel(for:)
    )
    notificationCoordinator.schedule(.unblockEnded(serverNames: names))
  }

  private func notifyDomainUnblockEnded(domain: String) {
    guard domainDedupe.shouldNotify(domain: domain, now: now()) else { return }
    notificationCoordinator.schedule(.domainUnblockEnded(domain: domain))
  }
}

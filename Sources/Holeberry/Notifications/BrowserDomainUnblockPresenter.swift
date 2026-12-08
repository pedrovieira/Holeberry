import Foundation
import HoleberryCore

/// The notification surface the presenter needs. `NotificationCoordinator` already matches it.
@MainActor
protocol BrowserUnblockNotifying {
  func scheduleDomainUnblockNoOps(
    _ outcomes: [UUID: DomainUnblockOutcome],
    domain: String,
    labelFor: (UUID) -> String?
  )
  func schedule(_ kind: UserNotificationKind)
}

extension NotificationCoordinator: BrowserUnblockNotifying {}

/// Runs the shared browser-tab unblock workflow and shows its feedback.
///
/// When the history check is off, this calls the caller's direct path, so the
/// menu and shortcut behave exactly as they did before the check existed.
@MainActor
final class BrowserDomainUnblockPresenter {
  private let unblocker: any BrowserDomainUnblocking
  private let notifier: any BrowserUnblockNotifying
  private let serverCatalog: any ServerCatalog
  private let alert: any AllowedSiteAlertPresenting
  private let isHistoryCheckEnabled: () -> Bool

  init(
    unblocker: any BrowserDomainUnblocking,
    notifier: any BrowserUnblockNotifying,
    serverCatalog: any ServerCatalog,
    alert: any AllowedSiteAlertPresenting,
    isHistoryCheckEnabled: @escaping () -> Bool
  ) {
    self.unblocker = unblocker
    self.notifier = notifier
    self.serverCatalog = serverCatalog
    self.alert = alert
    self.isHistoryCheckEnabled = isHistoryCheckEnabled
  }

  /// Reads the setting once. Off: runs `direct` only (main's unchanged path). On: workflow + feedback.
  func run(domain: String, duration: TimeInterval?, direct: () async -> Void) async {
    guard isHistoryCheckEnabled() else {
      await direct()
      return
    }
    let result = await unblocker.unblock(domain: domain, duration: duration)
    await present(result)
  }

  func present(_ result: BrowserDomainUnblockResult) async {
    let feedback = BrowserDomainUnblockFeedback(result: result)

    // Notifications are always scheduled before the alert.
    for (hostname, outcomes) in feedback.writtenOutcomes.sorted(by: { $0.key < $1.key }) {
      notifier.scheduleDomainUnblockNoOps(
        outcomes, domain: hostname, labelFor: serverCatalog.displayLabel(for:))
    }
    if let failureMessage = feedback.failureMessage {
      notifier.schedule(.unblockFailed(domain: result.requestedDomain, error: failureMessage))
    }

    guard !feedback.skippedDomains.isEmpty else { return }
    guard alert.confirmUnblockAnyway(domains: feedback.skippedDomains) else { return }

    let second = await unblocker.unblockAnyway(
      hostnames: feedback.skippedDomains,
      requestedDomain: result.requestedDomain,
      duration: result.duration
    )
    await present(second)
  }
}

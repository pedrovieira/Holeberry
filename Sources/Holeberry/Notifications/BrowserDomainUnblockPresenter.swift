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

extension BrowserUnblockNotifying {
  /// Feedback for a browser-tab unblock without the history check: "already allowlisted" only where every
  /// spelling already was, and one failure naming the spellings no server accepted.
  func presentDirectBrowserUnblock(
    _ result: BrowserHostUnblockResult, failureOrder: [UUID], labelFor: (UUID) -> String?
  ) {
    for (hostname, outcomes) in result.alreadyAllowlistedNotices.sorted(by: { $0.key < $1.key }) {
      scheduleDomainUnblockNoOps(outcomes, domain: hostname, labelFor: labelFor)
    }
    if let failure = result.failure(failureOrder: failureOrder) {
      schedule(.unblockFailed(domain: failure.domains.joined(separator: " and "), error: failure.message))
    }
  }
}

extension DomainUnblocking {
  /// Unblocks a Recently Blocked domain exactly as Pi-hole reported it. A timed unblock that no server
  /// accepted shows a failure; a permanent one stays quiet.
  func unblockReportedDomain(
    _ domain: String,
    duration: TimeInterval?,
    notifier: any BrowserUnblockNotifying,
    failureOrder: [UUID],
    labelFor: (UUID) -> String?
  ) async {
    let results = await unblock(domain: domain, duration: duration, scope: .all)
    if duration != nil {
      do {
        let outcomes = try results.successfulOutcomes(failureOrder: failureOrder)
        notifier.scheduleDomainUnblockNoOps(outcomes, domain: domain, labelFor: labelFor)
      } catch {
        notifier.schedule(.unblockFailed(domain: domain, error: error.localizedDescription))
      }
    } else {
      let outcomes = (try? results.successfulOutcomes(failureOrder: failureOrder)) ?? [:]
      notifier.scheduleDomainUnblockNoOps(outcomes, domain: domain, labelFor: labelFor)
    }
  }
}

/// Runs the shared browser-tab unblock workflow and shows its feedback.
///
/// When the history check is off, this calls the caller's direct path, so the
/// menu and shortcut behave exactly as they did before the check existed.
@MainActor
final class BrowserDomainUnblockPresenter {
  private let unblocker: any BrowserDomainUnblocking
  private let notifier: any BrowserUnblockNotifying
  private let serverCatalog: any ServerCatalog
  /// Swappable for testing; defaults to the real alert at the composition root.
  private let unblockConfirmation: @MainActor ([String]) -> Bool
  private let isHistoryCheckEnabled: () -> Bool

  init(
    unblocker: any BrowserDomainUnblocking,
    notifier: any BrowserUnblockNotifying,
    serverCatalog: any ServerCatalog,
    unblockConfirmation: @escaping @MainActor ([String]) -> Bool,
    isHistoryCheckEnabled: @escaping () -> Bool
  ) {
    self.unblocker = unblocker
    self.notifier = notifier
    self.serverCatalog = serverCatalog
    self.unblockConfirmation = unblockConfirmation
    self.isHistoryCheckEnabled = isHistoryCheckEnabled
  }

  /// Reads the setting once. Off: runs `direct` only (main's unchanged path). On: workflow + feedback.
  func run(domain: String, duration: TimeInterval?, direct: () async -> Void) async {
    guard isHistoryCheckEnabled() else {
      await direct()
      return
    }
    let result = await unblocker.tryUnblock(domain: domain, duration: duration) { domains in
      unblockConfirmation(domains)
    }
    await present(result)
  }

  func present(_ result: BrowserDomainUnblockResult) async {
    let feedback = BrowserDomainUnblockFeedback(result: result)

    // The alert runs inside `tryUnblock`; the write notifications follow it.
    for (hostname, outcomes) in feedback.writtenOutcomes.sorted(by: { $0.key < $1.key }) {
      notifier.scheduleDomainUnblockNoOps(
        outcomes, domain: hostname, labelFor: serverCatalog.displayLabel(for:))
    }
    if let failureMessage = feedback.failureMessage {
      let failedDomain =
        feedback.failedDomains.isEmpty
        ? result.requestedDomain
        : feedback.failedDomains.joined(separator: " and ")
      notifier.schedule(.unblockFailed(domain: failedDomain, error: failureMessage))
    }
  }
}

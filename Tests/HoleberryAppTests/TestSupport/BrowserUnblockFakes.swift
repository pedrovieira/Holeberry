import Foundation
import HoleberryCore

/// Ordered log shared by the notifier and alert fakes.
@MainActor
final class FakeEventLog {
  private(set) var entries: [String] = []

  func append(_ entry: String) {
    entries.append(entry)
  }
}

@MainActor
final class FakeBrowserUnblockNotifier: BrowserUnblockNotifying {
  let log: FakeEventLog
  private(set) var noOpCalls: [(outcomes: [UUID: DomainUnblockOutcome], domain: String)] = []
  private(set) var scheduledKinds: [String] = []

  init(log: FakeEventLog) {
    self.log = log
  }

  func scheduleDomainUnblockNoOps(
    _ outcomes: [UUID: DomainUnblockOutcome],
    domain: String,
    labelFor: (UUID) -> String?
  ) {
    noOpCalls.append((outcomes, domain))
    log.append("noop:\(domain)")
  }

  func schedule(_ kind: UserNotificationKind) {
    let description = String(describing: kind)
    scheduledKinds.append(description)
    log.append("notification:\(description)")
  }
}

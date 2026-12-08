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

@MainActor
final class FakeAllowedSiteAlert: AllowedSiteAlertPresenting {
  let log: FakeEventLog
  var answer: Bool
  private(set) var requestedDomains: [[String]] = []

  init(log: FakeEventLog, answer: Bool = false) {
    self.log = log
    self.answer = answer
  }

  func confirmUnblockAnyway(domains: [String]) -> Bool {
    requestedDomains.append(domains)
    log.append("alert")
    return answer
  }
}

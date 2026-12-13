import Foundation
import HoleberryCore

extension UserNotificationKind {
  /// Aggregates per-server gravity outcomes into one notification (or none).
  static func gravityOutcome(
    _ outcomes: [UUID: GravityUpdateOutcome],
    labelFor: (UUID) -> String?
  ) -> UserNotificationKind? {
    guard !outcomes.isEmpty else { return nil }

    let succeededCount = outcomes.values.filter { $0 == .succeeded }.count
    if succeededCount == outcomes.count {
      return .gravityUpdateCompleted
    }
    guard succeededCount > 0 else {
      return .gravityUpdateFailedAll
    }

    // With the 2-server cap, a partial run has exactly one non-succeeded server.
    let failure = outcomes.compactMap { id, outcome -> (serverName: String, category: String)? in
      switch outcome {
      case .succeeded:
        return nil
      case .noChange:
        return (labelFor(id) ?? "Pi-hole", "no change detected")
      case .failed(let error):
        return (labelFor(id) ?? "Pi-hole", error.gravityErrorCategory)
      }
    }.first
    guard let failure else { return nil }
    return .gravityUpdatePartiallyCompleted(failure: failure)
  }

  /// One "already allowlisted" notification per server, in dictionary order.
  static func domainNoOps(
    _ outcomes: [UUID: DomainUnblockOutcome],
    domain: String,
    labelFor: (UUID) -> String?
  ) -> [UserNotificationKind] {
    outcomes.compactMap { id, outcome in
      guard case .alreadyPresent(let enabled) = outcome else { return nil }
      return .domainAlreadyAllowlisted(domain: domain, serverName: labelFor(id) ?? "Pi-hole", enabled: enabled)
    }
  }
}

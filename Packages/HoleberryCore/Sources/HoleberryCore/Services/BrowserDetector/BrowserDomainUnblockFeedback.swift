import Foundation

/// What the app shows for a browser unblock result: main's regular unblock notifications
/// for writes, and the "Pi-hole isn't blocking" alert for skipped hostnames.
public struct BrowserDomainUnblockFeedback: Equatable, Sendable {
  /// Successful outcomes per written hostname (hostnames with no success are omitted).
  public let writtenOutcomes: [String: [UUID: DomainUnblockOutcome]]
  /// Body for one `unblockFailed` notification, or nil.
  public let failureMessage: String?
  /// Hostnames with at least one failed write, in candidate order.
  public let failedDomains: [String]
  /// Hostnames for the "Pi-hole isn't blocking" alert title: confirmed ALLOW only, in result order.
  public let alertDomains: [String]
  /// Hostnames "Unblock Anyway" writes: ALLOW-skipped and partner-skipped, in candidate order.
  public let skippedDomains: [String]

  public init(result: BrowserDomainUnblockResult) {
    failedDomains = Self.failedDomains(result)
    switch result.outcome {
    case .noServers, .inProgress:
      writtenOutcomes = [:]
      failureMessage = nil
      alertDomains = []
      skippedDomains = []
    case .failed(let error):
      writtenOutcomes = [:]
      failureMessage = error.localizedDescription
      alertDomains = []
      skippedDomains = []
    case .cancelled:
      writtenOutcomes = Self.successes(result.mutations)
      failureMessage = nil
      alertDomains = []
      skippedDomains = []
    default:
      writtenOutcomes = Self.successes(result.mutations)
      var messages: Set<String> = []
      for writes in result.mutations.values {
        for (serverID, write) in writes {
          guard case .failure(let error) = write else { continue }
          let label = result.serverLabels[serverID] ?? "Pi-hole"
          messages.insert("\(label): \(error.localizedDescription)")
        }
      }
      failureMessage = messages.isEmpty ? nil : messages.sorted().joined(separator: "; ")
      alertDomains = result.allowedDomains
      let skipped = result.allowedDomains + result.partnerSkippedDomains
      let ordered = result.candidateDomains.filter { skipped.contains($0) }
      skippedDomains = ordered + skipped.filter { !ordered.contains($0) }
    }
  }

  private static func failedDomains(_ result: BrowserDomainUnblockResult) -> [String] {
    result.candidateDomains.filter { domain in
      result.mutations[domain]?.values.contains { write in
        if case .failure = write { return true }
        return false
      } == true
    }
  }

  private static func successes(
    _ mutations: [String: [UUID: Result<DomainUnblockOutcome, ServerError>]]
  ) -> [String: [UUID: DomainUnblockOutcome]] {
    mutations.reduce(into: [:]) { successes, entry in
      let outcomes = entry.value.compactMapValues { try? $0.get() }
      if !outcomes.isEmpty { successes[entry.key] = outcomes }
    }
  }
}

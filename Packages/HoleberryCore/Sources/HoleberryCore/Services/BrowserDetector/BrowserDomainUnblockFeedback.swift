import Foundation

/// What the app shows for a browser unblock result: main's regular unblock notifications
/// for writes, and the "isn't blocked by Pi-hole" alert for skipped hostnames.
public struct BrowserDomainUnblockFeedback: Equatable, Sendable {
  /// Successful outcomes per written hostname (hostnames with no success are omitted).
  public let writtenOutcomes: [String: [UUID: DomainUnblockOutcome]]
  /// Body for one `unblockFailed` notification, or nil.
  public let failureMessage: String?
  /// Hostnames for the alert, in result order.
  public let skippedDomains: [String]

  public init(result: BrowserDomainUnblockResult) {
    switch result.outcome {
    case .noServers, .inProgress:
      writtenOutcomes = [:]
      failureMessage = nil
      skippedDomains = []
    case .failed(let error):
      writtenOutcomes = [:]
      failureMessage = error.localizedDescription
      skippedDomains = []
    case .cancelled:
      writtenOutcomes = Self.successes(result.mutations)
      failureMessage = nil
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
      skippedDomains = result.allowedDomains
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

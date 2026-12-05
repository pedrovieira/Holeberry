import Foundation

@testable import HoleberryCore

/// A fixed unblock policy for tests: it owns every entry and maps removal
/// errors to `.retry` unless the test says otherwise.
struct StubDomainUnblockPolicy: DomainUnblockPolicy {
  var identityMap: [String: String] = [:]
  var token: String = "stub-token"
  var adoptAfterFailedAdd = false
  var classification: ExistingClassification?
  var removal: RemovalOutcome = .retry

  func identity(for domain: String) -> String {
    let key = domain.lowercased()
    return identityMap[key] ?? key
  }

  func validatedIdentity(for domain: String) throws -> String {
    identity(for: domain)
  }

  func makeToken() -> String {
    token
  }

  func comment(forToken token: String?) -> String {
    token.map { "stub-comment:\($0)" } ?? "stub-permanent"
  }

  func isOwned(_ entry: DomainEntry, by record: TempUnblockRecord) -> Bool {
    true
  }

  func shouldAdoptAfterFailedAdd(
    error: any Error, existing: DomainEntry, token: String, temporary: Bool
  ) -> Bool {
    adoptAfterFailedAdd
  }

  func classifyExisting(
    _ entry: DomainEntry, token: String, record: TempUnblockRecord?, temporary: Bool
  ) -> ExistingClassification {
    classification ?? .alreadyPresent(enabled: entry.enabled)
  }

  func removalOutcome(for error: any Error) -> RemovalOutcome {
    removal
  }
}

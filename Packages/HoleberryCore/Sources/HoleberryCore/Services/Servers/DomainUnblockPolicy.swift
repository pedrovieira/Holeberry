import Foundation

/// What a removal attempt found.
enum RemovalOutcome {
  case removed
  case alreadyGone
  case notOurs
  case retry
}

/// How the coordinator should treat an existing, enabled allow entry.
enum ExistingClassification: Sendable, Equatable {
  /// This request's token matched: start or renew its record.
  case recover
  /// The saved record owns the entry and the request is temporary: renew it.
  case renew
  /// The saved record owns the entry and the request is permanent: cancel local cleanup.
  case promote
  /// The entry belongs to someone else or to no saved record.
  case alreadyPresent(enabled: Bool?)
}

/// Provider rules for domain unblocks. The coordinator owns records, timers and storage;
/// a policy only decides. One policy per coordinator, chosen when the coordinator is built.
protocol DomainUnblockPolicy: Sendable {
  /// Normalizes a domain to the identity used for exact entries and saved records.
  func identity(for domain: String) -> String
  /// Normalizes a domain or throws `ServerError.invalidDomain` when it is unusable.
  func validatedIdentity(for domain: String) throws -> String
  /// Creates the ownership token for one unblock request.
  func makeToken() -> String
  /// Builds the server comment for a request; `nil` token means a permanent unblock.
  func comment(forToken token: String?) -> String
  /// Returns whether the entry still belongs to the saved record.
  func isOwned(_ entry: DomainEntry, by record: TempUnblockRecord) -> Bool
  /// Returns whether a failed add should be resolved from the existing entry instead of rethrown.
  func shouldAdoptAfterFailedAdd(error: any Error, existing: DomainEntry, token: String, temporary: Bool) -> Bool
  /// Classifies an entry that exists and is not disabled.
  func classifyExisting(
    _ entry: DomainEntry, token: String, record: TempUnblockRecord?, temporary: Bool
  ) -> ExistingClassification
  /// Maps a removal error to the coordinator's cleanup decision.
  func removalOutcome(for error: any Error) -> RemovalOutcome
}

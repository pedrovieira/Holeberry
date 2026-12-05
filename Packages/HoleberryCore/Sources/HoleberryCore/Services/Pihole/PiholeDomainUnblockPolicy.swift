import Foundation

/// Pi-hole's rules for domain unblocks: shared domain identity, ownership
/// comments, lost-insert recovery, and error mapping. One per server version.
struct PiholeDomainUnblockPolicy: DomainUnblockPolicy {
  static let permanentComment = "via holeberryapp.com"
  static let tokenPrefix = "via holeberryapp.com / "

  let version: ServerVersion

  func identity(for domain: String) -> String {
    PiholeDomain.identity(domain)
  }

  func validatedIdentity(for domain: String) throws -> String {
    try PiholeDomain.validatedIdentity(domain)
  }

  func makeToken() -> String {
    "\(Self.tokenPrefix)\(UUID().uuidString)"
  }

  func comment(forToken token: String?) -> String {
    token ?? Self.permanentComment
  }

  func isOwned(_ entry: DomainEntry, by record: TempUnblockRecord) -> Bool {
    switch version {
    case .v5:
      // v5 trusts the saved record alone; it does not compare the entry comment.
      return true
    case .v6:
      return entry.comment == record.uuid
    }
  }

  func shouldAdoptAfterFailedAdd(
    error: any Error, existing: DomainEntry, token: String, temporary: Bool
  ) -> Bool {
    // An insert may commit before its response is lost. This call's token
    // stays stable across mutation retries, so that attempt can be adopted.
    if existing.comment == token, temporary { return true }
    guard version == .v6 else { return false }
    // Failed v6 inserts can use 400, a 201 with processed errors, or an
    // unparseable reply. Resolve them from the row rather than hint text.
    switch error {
    case ServerError.server(400, _), ServerError.server(201, _), ServerError.decoding:
      return true
    default:
      return false
    }
  }

  func classifyExisting(
    _ entry: DomainEntry, token: String, record: TempUnblockRecord?, temporary: Bool
  ) -> ExistingClassification {
    if entry.comment == token, temporary { return .recover }
    if let record, isOwned(entry, by: record) {
      return temporary ? .renew : .promote
    }
    return .alreadyPresent(enabled: entry.enabled)
  }

  func removalOutcome(for error: any Error) -> RemovalOutcome {
    switch error {
    case ServerError.unknown, ServerError.invalidDomain, ServerError.server(404, _):
      return .alreadyGone
    default:
      return .retry
    }
  }
}

import Foundation

/// The comment text Pi-hole stores for a managed allow entry.
enum PiholeUnblockComment {
  static let permanent = "via holeberryapp.com"
  static let tokenPrefix = "via holeberryapp.com / "
}

/// Pi-hole's shared unblock rules: domain identity, ownership comments, lost-insert
/// recovery, and error mapping. Each Pi-hole release adds its own ownership checks.
protocol PiholeDomainUnblockPolicy: DomainUnblockPolicy {}

extension PiholeDomainUnblockPolicy {
  func identity(for domain: String) -> String {
    PiholeDomain.identity(domain)
  }

  func validatedIdentity(for domain: String) throws -> String {
    try PiholeDomain.validatedIdentity(domain)
  }

  func makeToken() -> String {
    "\(PiholeUnblockComment.tokenPrefix)\(UUID().uuidString)"
  }

  func comment(forToken token: String?) -> String {
    token ?? PiholeUnblockComment.permanent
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

/// Pi-hole v5 owns an entry from the saved record alone.
struct PiholeV5DomainUnblockPolicy: PiholeDomainUnblockPolicy {
  func isOwned(_ entry: DomainEntry, by record: TempUnblockRecord) -> Bool {
    // v5 trusts the saved record alone; it does not compare the entry comment.
    true
  }

  func shouldAdoptAfterFailedAdd(
    error: any Error, existing: DomainEntry, token: String, temporary: Bool
  ) -> Bool {
    // An insert may commit before its response is lost. This call's token
    // stays stable across mutation retries, so that attempt can be adopted.
    existing.comment == token && temporary
  }
}

/// Pi-hole v6 owns an entry only when its comment carries the record's token.
struct PiholeV6DomainUnblockPolicy: PiholeDomainUnblockPolicy {
  func isOwned(_ entry: DomainEntry, by record: TempUnblockRecord) -> Bool {
    entry.comment == record.uuid
  }

  func shouldAdoptAfterFailedAdd(
    error: any Error, existing: DomainEntry, token: String, temporary: Bool
  ) -> Bool {
    // An insert may commit before its response is lost. This call's token
    // stays stable across mutation retries, so that attempt can be adopted.
    if existing.comment == token, temporary { return true }
    // Failed v6 inserts can use 400, a 201 with processed errors, or an
    // unparseable reply. Resolve them from the row rather than hint text.
    switch error {
    case ServerError.server(400, _), ServerError.server(201, _), ServerError.decoding:
      return true
    default:
      return false
    }
  }
}

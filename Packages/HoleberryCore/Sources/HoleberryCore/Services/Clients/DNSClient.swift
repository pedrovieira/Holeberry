import Foundation

/// Read-only Pi-hole API operations: identity, status checks, query reads, and session teardown.
@MainActor
public protocol DNSReadClient: AnyObject, Sendable {
  var id: UUID { get }
  /// Server version; fixed when the client is built.
  var version: ServerVersion { get }
  var isPasswordless: Bool { get async }

  // MARK: - Status & queries

  /// Proves the current credential is accepted and the server is reachable.
  /// Use it to check a new or changed credential; poll with `checkStatus()`.
  /// `checkStatus()` alone does not prove the credential: Pi-hole v5 before 5.18 answers it without one.
  func verifyCredential() async throws
  func checkStatus() async throws -> BlockingStatus
  func getQuerySummary() async throws -> QuerySummary
  func getRecentBlocked(forClientIp: String?, interval: DateInterval) async throws -> [BlockedDomain]

  // MARK: - Session

  /// Ends the session. Final: later requests fail. Calling it again sends no second session revocation.
  func close() async
}

/// A client that can change server state. Package access: the app and widget targets cannot see it.
/// Rule `noPublicControlPath`: no `public` declaration in HoleberryCore may return or accept
/// `any DNSControlClient`, a concrete service (`PiholeV5Service`, `PiholeV6Service`), or a client
/// factory. Read-only consumers outside Core get `any DNSReadClient` (see `DNSReadOnlyClient`).
@MainActor
package protocol DNSControlClient: DNSReadClient {
  // MARK: - Domain operations

  func addDomain(_ domain: String, to list: DomainListType, comment: String?) async throws -> DomainAddOutcome
  func deleteDomain(_ domain: String, from list: DomainListType) async throws
  func getDomains(from list: DomainListType) async throws -> [DomainEntry]
  func getDomain(_ domain: String, from list: DomainListType) async throws -> DomainEntry?

  // MARK: - Blocking

  func setBlocking(enabled: Bool, duration: TimeInterval?) async throws

  // MARK: - Gravity

  /// Triggers a blocklist refresh (gravity update on Pi-hole)
  func refreshBlocklists() async throws
}

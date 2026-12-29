import Foundation

/// Read-only Pi-hole API operations: status checks, query reads, and session teardown.
@MainActor
public protocol DNSReadClient: AnyObject, Sendable {
  // MARK: - Status & queries

  /// Proves the current credential is accepted and the server is reachable.
  /// Use it to check a new or changed credential; poll with `checkStatus()`.
  /// `checkStatus()` alone does not prove the credential: Pi-hole v5 before 5.18 answers it without one.
  /// Returns `true` when the server accepts requests without a password (Pi-hole v5: empty API token;
  /// v6: the login reply carries no session).
  @discardableResult
  func verifyCredential() async throws -> Bool
  func checkStatus() async throws -> BlockingStatus
  func getQuerySummary() async throws -> QuerySummary
  /// Most-blocked domains, highest count first. Pi-hole covers the last 24 hours by default;
  /// a server can be set to keep less.
  /// Empty when nothing was blocked or when the server hides its domains.
  func getTopBlockedDomains(limit: Int) async throws -> [BlockedDomainCount]
  /// Query counts for each device, highest first. Pi-hole covers the last 24 hours by default;
  /// a server can be set to keep less. Empty when there were no queries or when the server hides its devices.
  func getDeviceQueryCounts(limit: Int) async throws -> [DeviceQueryCount]
  /// Query counts in time slots for about the last 24 hours, oldest first. Each slot carries its own duration.
  func getQueryCountHistory() async throws -> [QueryCountSlot]
  func getRecentBlocked(forClientIp: String?, interval: DateInterval) async throws -> [BlockedDomain]
  /// Reads recent query history for each domain, keyed by the input strings exactly as passed.
  func getDomainQueryHistory(
    domains: [String], forClientIP: String, interval: DateInterval
  ) async throws -> [String: DomainQueryHistory]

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

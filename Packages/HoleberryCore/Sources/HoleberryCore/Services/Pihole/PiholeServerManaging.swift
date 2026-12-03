import Foundation

/// Reads and blocking operations on the configured servers; fan-out calls
/// return per-server results keyed by id.
@MainActor
public protocol PiholeServerManaging: ServerCatalog, Sendable {
  func getBlockingStatus(scope: ServerScope) async -> [UUID: Result<BlockingStatus, PiholeError>]

  /// Single-server health check. Returns nil for an unknown server id.
  func checkServer(id: UUID) async -> Result<BlockingStatus, PiholeError>?
  func setBlocking(enabled: Bool, duration: TimeInterval?, scope: ServerScope) async -> [UUID: Bool]
  func getQuerySummary(scope: ServerScope) async -> [UUID: Result<QuerySummary, PiholeError>]

  /// Triggers a gravity update on the selected servers; unsupported ones are skipped.
  func updateGravity(scope: ServerScope) async -> [UUID: Result<Void, PiholeError>]
  func getRecentBlocked(forClientIp: String?, interval: DateInterval) async throws -> [BlockedDomain]
}

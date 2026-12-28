import Foundation

/// Reads and blocking operations on the configured servers; fan-out calls
/// return per-server results keyed by id.
@MainActor
public protocol ServerOperating: ServerCatalog, Sendable {
  func getBlockingStatus(scope: ServerScope) async -> [UUID: Result<BlockingStatus, ServerError>]

  /// Single-server health check. Returns nil for an unknown server id.
  func checkServer(id: UUID) async -> Result<BlockingStatus, ServerError>?
  func setBlocking(enabled: Bool, duration: TimeInterval?, scope: ServerScope) async -> [UUID: Bool]
  func getQuerySummary(scope: ServerScope) async -> [UUID: Result<QuerySummary, ServerError>]

  /// Triggers a blocklist refresh (gravity) on the selected servers; unsupported ones are skipped.
  func refreshBlocklists(scope: ServerScope) async -> [UUID: Result<Void, ServerError>]

  /// Reads recent blocked queries from the selected servers without merging, so a failed server
  /// stays visible.
  func getRecentBlockedResults(
    forClientIp: String?, interval: DateInterval, scope: ServerScope
  ) async -> [UUID: Result<[BlockedDomain], ServerError>]
  func getRecentBlocked(forClientIp: String?, interval: DateInterval) async throws -> [BlockedDomain]
}

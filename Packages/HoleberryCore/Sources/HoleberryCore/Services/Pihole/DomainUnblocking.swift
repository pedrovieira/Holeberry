import Foundation

/// Multi-server domain unblocking operations.
@MainActor
public protocol DomainUnblocking {
  func unblock(domain: String, duration: TimeInterval) async throws -> [UUID: DomainUnblockOutcome]
  func addToAllowlist(domain: String) async -> [UUID: DomainUnblockOutcome]

  /// Unblocks this exact hostname (no `www.` stripping) on every configured server through its
  /// coordinator. `nil` duration is permanent. Keeps every server's result.
  func unblockHostname(
    _ hostname: String, duration: TimeInterval?
  ) async -> [UUID: Result<DomainUnblockOutcome, ServerError>]

  /// Whether Holeberry holds a temporary unblock record for this exact hostname on any server.
  func ownsTemporaryUnblock(hostname: String) -> Bool
}

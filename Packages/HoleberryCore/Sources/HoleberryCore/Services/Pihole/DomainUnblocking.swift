import Foundation

/// Multi-server domain unblocking operations.
@MainActor
public protocol DomainUnblocking {
  /// Unblocks `domain` exactly as given (no `www.` stripping) on every configured server through its
  /// coordinator. `nil` duration is permanent. Keeps every server's result; empty when no server is configured.
  func unblock(
    domain: String, duration: TimeInterval?
  ) async -> [UUID: Result<DomainUnblockOutcome, ServerError>]

  /// Whether Holeberry holds a temporary unblock record for this exact hostname on any server.
  func ownsTemporaryUnblock(hostname: String) -> Bool
}

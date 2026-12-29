import Foundation

/// Multi-server domain unblocking operations.
@MainActor
public protocol DomainUnblocking {
  /// Unblocks `domain` exactly as given (no `www.` stripping) on the servers in `scope` through their
  /// coordinators. `nil` duration is permanent. Keeps every server's result. `.noTarget` or no configured
  /// server gives an empty result; an unknown server ID gives a "Server not found" failure.
  func unblock(
    domain: String, duration: TimeInterval?, scope: ServerScope
  ) async -> [UUID: Result<DomainUnblockOutcome, ServerError>]

  /// Whether Holeberry holds a temporary unblock record for this exact hostname on any server.
  func ownsTemporaryUnblock(hostname: String) -> Bool
}

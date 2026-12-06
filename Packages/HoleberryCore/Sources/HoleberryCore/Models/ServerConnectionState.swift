import Foundation

/// The connection state of a single Pi-hole instance, shown in Settings → Servers.
public enum ServerConnectionState: Equatable, Sendable {
  case healthy
  case authError(reason: AuthFailureReason)
  case unreachable(lastSeen: Date?)
  /// The server's TLS certificate failed validation or no longer matches the
  /// saved pin. Reaching the server needs a new trust decision.
  case certificateRejected(lastSeen: Date?)
}

/// Why authentication failed. An enum — not copy — so labels stay localizable.
public enum AuthFailureReason: Equatable, Sendable {
  case missingCredential
  case passwordMayHaveChanged
  case authenticationFailed
  case totpRequired
  case rateLimited
  case sessionLimitReached
}

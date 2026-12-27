import Foundation

/// The connection state of a single Pi-hole instance, shown in Settings → Servers.
public enum ServerConnectionState: Equatable, Sendable {
  case healthy
  case authError(reason: AuthFailureReason)
  case unreachable(lastSeen: Date?)
  /// The server's TLS certificate failed validation or no longer matches the
  /// saved pin. Reaching the server needs a new trust decision. `host` is the
  /// failing host when known.
  case certificateRejected(lastSeen: Date?, host: String? = nil)

  /// True for rows that carry a more actionable diagnosis than a transient
  /// network failure. A plain poll failure must not erase them.
  var isActionable: Bool {
    switch self {
    case .authError, .certificateRejected:
      return true
    case .healthy, .unreachable:
      return false
    }
  }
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

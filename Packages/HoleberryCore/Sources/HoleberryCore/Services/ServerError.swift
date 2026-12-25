import Foundation

/// Typed errors returned by Pi-hole service operations. Conforms to `LocalizedError` for user-facing messages.
public enum ServerError: Error, LocalizedError, Equatable {
  case unauthorized
  case network(String)
  case server(Int, String?)
  case tlsUntrusted
  case invalidDomain(String)
  case invalidServerURL
  case decoding(String)
  case unexpectedResponse(String)
  case totpRequired
  case invalidCredentials
  case missingCredential
  case rateLimited
  case reauthenticationFailed
  case sessionLimitReached
  case unknown(String)
  case unsupported(String)

  public var errorDescription: String? {
    switch self {
    case .unauthorized:
      return "Authentication failed. Check your credential."
    case .network(let description):
      return "Network error: \(description)"
    case .server(let code, let message):
      if let message {
        return "Server error (\(code)): \(message)"
      }
      return "Server error (\(code))"
    case .tlsUntrusted:
      return "Untrusted TLS certificate"
    case .invalidDomain(let name):
      return "Not a valid domain: \(name)"
    case .invalidServerURL:
      return "Invalid server URL. Use an http or https address."
    case .decoding(let description):
      return "Failed to parse response: \(description)"
    case .unexpectedResponse(let description):
      let hint = "Check the address and port, and any proxy between Holeberry and the server."
      return "The server's reply does not look like a Pi-hole response: \(description). \(hint)"
    case .totpRequired:
      return "This Pi-hole uses 2FA. Use an app password."
    case .invalidCredentials:
      return "Invalid Pi-hole password or application password."
    case .missingCredential:
      return "No saved credential for this server."
    case .rateLimited:
      return "Login rate limited. Please wait before trying again."
    case .reauthenticationFailed:
      return "Session re-authentication failed. The Pi-hole may be unreachable or the password was changed."
    case .sessionLimitReached:
      return "Pi-hole session limit reached. Sign out from other clients."
    case .unknown(let description):
      return "Unexpected error: \(description)"
    case .unsupported(let description):
      return description
    }
  }
}

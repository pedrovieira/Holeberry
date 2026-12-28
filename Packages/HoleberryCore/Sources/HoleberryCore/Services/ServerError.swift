import Foundation

/// Typed errors returned by Pi-hole service operations. Conforms to `LocalizedError` for user-facing messages.
public enum ServerError: Error, LocalizedError, Equatable {
  case unauthorized
  case network(String)
  case server(Int, String?)
  case tlsUntrusted(host: String?)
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
      return "Couldn't sign in. Check your password or API token."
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
    case .decoding:
      return "Holeberry couldn't read the server's response."
    case .unexpectedResponse:
      return "This doesn't look like a Pi-hole. Check the address, port, and any proxy."
    case .totpRequired:
      return "This Pi-hole uses two-factor authentication. Use an app password."
    case .invalidCredentials:
      return "Invalid Pi-hole password or app password."
    case .missingCredential:
      return "No saved password or token for this server."
    case .rateLimited:
      return "Too many sign-in attempts. Wait, then try again."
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

  /// The detailed error text for logs, including the technical detail that
  /// `errorDescription` omits. Never log `String(describing: error)`: a
  /// `URLError` can contain the request URL, and Pi-hole v5 puts the API token
  /// in that URL.
  public var logDescription: String {
    switch self {
    case .decoding(let description):
      return "Failed to parse response: \(description)"
    case .unexpectedResponse(let description):
      return "Unexpected response: \(description)"
    default:
      return errorDescription ?? ""
    }
  }

  /// The detailed error text for logs, including the technical detail that
  /// `errorDescription` omits. Never log `String(describing: error)`: a
  /// `URLError` can contain the request URL, and Pi-hole v5 puts the API token
  /// in that URL.
  public static func logDescription(for error: any Error) -> String {
    if let serverError = error as? ServerError {
      return serverError.logDescription
    }
    return error.localizedDescription
  }
}

import Foundation

/// Why a server's certificate needs attention, derived from its rejected
/// connection state.
public enum CertificateIssue: Equatable, Sendable {
  /// The saved pin no longer matches the certificate the server presents.
  case certificateChanged
  /// The server is HTTPS but has no pin, or only system trust.
  case certificateUntrusted
  /// The saved URL is plain HTTP, so the certificate was never checked.
  case insecureRedirect

  public init?(config: ServerConfig, state: ServerConnectionState?) {
    guard case .certificateRejected = state else { return nil }
    guard let url = ServerConfig.validatedURL(config.url) else { return nil }
    switch url.scheme?.lowercased() {
    case "http":
      self = .insecureRedirect
    case "https":
      if case .pinned = config.trust {
        self = .certificateChanged
      } else {
        self = .certificateUntrusted
      }
    default:
      return nil
    }
  }
}

extension ServerConfig {
  /// Returns `url` with its scheme changed from http to https, keeping host,
  /// port, and path. Nil when `url` is not a valid http URL.
  public static func httpsURL(for url: String) -> String? {
    guard let validURL = validatedURL(url),
      validURL.scheme?.lowercased() == "http",
      var components = URLComponents(url: validURL, resolvingAgainstBaseURL: false)
    else {
      return nil
    }
    components.scheme = "https"
    return components.string
  }
}

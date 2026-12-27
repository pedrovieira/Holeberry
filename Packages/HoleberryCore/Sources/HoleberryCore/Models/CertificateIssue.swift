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
  /// The rejection comes from a host other than the saved URL's host.
  case untrustedRedirect(host: String)

  public init?(config: ServerConfig, state: ServerConnectionState?) {
    guard case .certificateRejected(_, let host)? = state else { return nil }
    guard let url = ServerConfig.validatedURL(config.url) else { return nil }
    if let redirectHost = ServerURLUtils.differentHost(host, from: config.url) {
      self = .untrustedRedirect(host: redirectHost)
      return
    }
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

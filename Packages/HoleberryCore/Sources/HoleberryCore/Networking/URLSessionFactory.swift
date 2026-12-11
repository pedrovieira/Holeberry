import Foundation

/// Creates HTTP transports for one caller-owned session.
///
/// The caller chooses the configuration, the single host the session may talk
/// to, and that host's optional certificate pin. The factory attaches the shared
/// certificate-trust policy. It never selects a session mode on its own.
@MainActor
public protocol URLSessionFactory {
  /// Creates a transport owned by the caller, who must invalidate each returned
  /// session after use.
  func makeSession(
    configuration: URLSessionConfiguration,
    host: String?,
    pinnedCertificateSHA256: String?
  ) -> any HTTPRequestable
}

/// Production factory: the supplied configuration plus `CertificateTrustDelegate`.
@MainActor
public struct ConcreteURLSessionFactory: URLSessionFactory {
  public init() {}

  public func makeSession(
    configuration: URLSessionConfiguration,
    host: String?,
    pinnedCertificateSHA256: String?
  ) -> any HTTPRequestable {
    let delegate = CertificateTrustDelegate(
      host: host,
      pinnedCertificateSHA256: pinnedCertificateSHA256
    )
    return URLSession(configuration: configuration, delegate: delegate, delegateQueue: nil)
  }
}

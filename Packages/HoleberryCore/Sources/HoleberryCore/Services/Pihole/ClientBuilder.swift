import Foundation

/// Builds a bare client for one server, owning the transport session for the
/// duration of the build.
@MainActor
struct ClientBuilder {
  private let urlSessionFactory: any URLSessionFactory

  init(urlSessionFactory: any URLSessionFactory) {
    self.urlSessionFactory = urlSessionFactory
  }

  /// Builds the transport for a version probe. The caller invalidates it.
  func makeDetectionSession(for urlString: String, pin: String?) -> any HTTPRequestable {
    urlSessionFactory.makeSession(
      configuration: .ephemeral,
      host: host(for: urlString),
      pinnedCertificateSHA256: pin
    )
  }

  /// Builds a bare client for `config`, discarding the session when construction fails.
  ///
  /// The session trusts only `config.url`'s host with the pin from
  /// `config.trust`: each session talks to one server. The transport is owned by
  /// whoever holds the returned client: it releases the session on `close()`.
  /// No one else keeps it, so a failed build must tear it down here or the
  /// orphaned session outlives the attempt.
  func buildClient(
    using factory: any DNSClientFactory,
    config: ServerConfig,
    credential: String
  ) throws -> any DNSControlClient {
    let session = urlSessionFactory.makeSession(
      configuration: .ephemeral,
      host: host(for: config.url),
      pinnedCertificateSHA256: config.trust?.pinnedCertificateSHA256
    )
    do {
      return try factory.buildClient(config: config, credential: credential, session: session)
    } catch {
      session.invalidateAndCancel()
      throw error
    }
  }

  /// The only host this server's session may accept, if the URL has one.
  private func host(for urlString: String) -> String? {
    ServerConfig.validatedURL(urlString)?.host
  }
}

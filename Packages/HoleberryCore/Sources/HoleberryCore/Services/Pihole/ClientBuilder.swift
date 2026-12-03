import Foundation

/// Builds a bare client or a decorated service for one server, owning the
/// transport session for the duration of the build.
@MainActor
struct ClientBuilder {
  private let urlSessionFactory: any URLSessionFactory

  init(urlSessionFactory: any URLSessionFactory) {
    self.urlSessionFactory = urlSessionFactory
  }

  /// Builds the transport for a version probe. The caller invalidates it.
  func makeDetectionSession(for urlString: String) -> any HTTPRequestable {
    urlSessionFactory.makeSession(
      configuration: .ephemeral, trustedHosts: trustedHosts(for: urlString))
  }

  /// Builds a bare client for `config`, discarding the session when construction fails.
  ///
  /// The session trusts only `config.url`'s host: each session talks to one server.
  /// The transport is owned by whoever holds the returned client: it releases the
  /// session on `close()`. No one else keeps it, so a failed build must tear it
  /// down here or the orphaned session outlives the attempt.
  func buildClient(
    using factory: any PiholeClientFactory,
    config: ServerConfig,
    credential: String
  ) throws -> any PiholeAPIProviding {
    let session = urlSessionFactory.makeSession(
      configuration: .ephemeral, trustedHosts: trustedHosts(for: config.url))
    do {
      return try factory.buildClient(config: config, credential: credential, session: session)
    } catch {
      session.invalidateAndCancel()
      throw error
    }
  }

  /// Builds a decorated service for `config`, discarding the session when construction fails.
  ///
  /// The session trusts only `config.url`'s host: each session talks to one server.
  /// The transport is owned by the returned service: it releases the session on
  /// `close()` (for v6, through its session actor). No one else keeps it, so a
  /// failed build must tear it down here or the orphaned session outlives the attempt.
  func buildService(
    using factory: any PiholeServiceFactory,
    config: ServerConfig,
    credential: String
  ) throws -> any PiholeServiceProviding {
    let session = urlSessionFactory.makeSession(
      configuration: .ephemeral, trustedHosts: trustedHosts(for: config.url))
    do {
      return try factory.buildService(config: config, credential: credential, session: session)
    } catch {
      session.invalidateAndCancel()
      throw error
    }
  }

  /// The hosts this server's session may accept: only its own host, if the URL has one.
  private func trustedHosts(for urlString: String) -> Set<String> {
    Set([ServerConfig.validatedURL(urlString)?.host].compactMap { $0 })
  }
}

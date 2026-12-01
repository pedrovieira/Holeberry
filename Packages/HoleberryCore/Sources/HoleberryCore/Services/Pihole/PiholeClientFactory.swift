import Foundation

/// Builds a bare Pi-hole API client for a given server configuration.
///
/// Split out of `PiholeServiceFactory` so read-only callers can build clients
/// without access to the temporary-unblock decorator.
@MainActor
public protocol PiholeClientFactory {
  /// Builds the bare API client for a server, without the temporary-unblock decorator.
  func buildClient(
    config: ServerConfig,
    credential: String,
    session: any HTTPRequestable
  ) throws -> any PiholeAPIProviding
}

/// Production client factory. Builds the bare API client for a server, without
/// the temporary-unblock decorator.
public struct ConcretePiholeClientFactory: PiholeClientFactory {
  private let authSessionFactory: any AuthSessionFactory

  public init(authSessionFactory: any AuthSessionFactory) {
    self.authSessionFactory = authSessionFactory
  }

  public func buildClient(
    config: ServerConfig,
    credential: String,
    session: any HTTPRequestable
  ) throws -> any PiholeAPIProviding {
    guard let url = URL(string: config.url),
      let scheme = url.scheme?.lowercased(),
      scheme == "http" || scheme == "https",
      let host = url.host,
      !host.isEmpty
    else {
      throw PiholeError.unknown("Invalid server URL")
    }

    switch config.version {
    case .v6:
      let authSession = try authSessionFactory.makeSession(
        host: url, password: credential, urlSession: session, piHoleVersion: config.version
      )
      return PiholeV6Service(
        id: config.id,
        label: config.label,
        url: config.url,
        version: config.version,
        baseURL: url,
        urlSession: session,
        authSession: authSession
      )
    case .v5:
      return PiholeV5Service(
        id: config.id,
        label: config.label,
        url: config.url,
        version: config.version,
        baseURL: url,
        session: session,
        apiToken: credential
      )
    }
  }
}

import Foundation

/// Builds a bare Pi-hole API client for a server configuration.
@MainActor
public protocol PiholeClientFactory {
  func buildClient(
    config: ServerConfig,
    credential: String,
    session: any HTTPRequestable
  ) throws -> any PiholeAPIProviding
}

/// Production client factory.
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
    guard let url = ServerConfig.validatedURL(config.url) else {
      throw ServerError.invalidServerURL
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

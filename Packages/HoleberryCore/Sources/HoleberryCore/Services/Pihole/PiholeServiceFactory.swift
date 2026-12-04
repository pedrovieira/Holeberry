import Foundation

/// Builds bare clients for server configurations.
@MainActor
public protocol PiholeServiceFactory: PiholeClientFactory {}

public struct ConcretePiholeServiceFactory: PiholeServiceFactory {
  private let clientFactory: ConcretePiholeClientFactory

  public init(authSessionFactory: any AuthSessionFactory) {
    self.clientFactory = ConcretePiholeClientFactory(authSessionFactory: authSessionFactory)
  }

  public func buildClient(
    config: ServerConfig,
    credential: String,
    session: any HTTPRequestable
  ) throws -> any PiholeAPIProviding {
    try clientFactory.buildClient(config: config, credential: credential, session: session)
  }
}

import Foundation

/// Builds an application-facing Pi-hole service for a given server configuration.
///
/// The protocol lets tests inject a mock; the production implementation is
/// `ConcretePiholeServiceFactory`, which wraps each service in
/// `TemporaryUnblockPiholeServiceDecorator`.
@MainActor
public protocol PiholeServiceFactory: PiholeClientFactory {
  func buildService(
    config: ServerConfig,
    credential: String,
    session: any HTTPRequestable
  ) throws -> any PiholeServiceProviding
}

public struct ConcretePiholeServiceFactory: PiholeServiceFactory {
  private let clientFactory: ConcretePiholeClientFactory
  private let tempUnblockStore: any TempUnblockStoring

  public init(
    authSessionFactory: any AuthSessionFactory,
    tempUnblockStore: any TempUnblockStoring
  ) {
    self.clientFactory = ConcretePiholeClientFactory(authSessionFactory: authSessionFactory)
    self.tempUnblockStore = tempUnblockStore
  }

  public func buildClient(
    config: ServerConfig,
    credential: String,
    session: any HTTPRequestable
  ) throws -> any PiholeAPIProviding {
    try clientFactory.buildClient(config: config, credential: credential, session: session)
  }

  public func buildService(
    config: ServerConfig,
    credential: String,
    session: any HTTPRequestable
  ) throws -> any PiholeServiceProviding {
    let raw = try clientFactory.buildClient(config: config, credential: credential, session: session)
    return TemporaryUnblockPiholeServiceDecorator(service: raw, storage: tempUnblockStore)
  }
}

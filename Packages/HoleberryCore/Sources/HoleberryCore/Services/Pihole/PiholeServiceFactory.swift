import Foundation

/// Builds an application-facing Pi-hole service for a given server configuration.
///
/// Extracted so `PiholeServerManager` depends on the seam and tests can inject
/// a mock; the production implementation is `ConcretePiholeServiceFactory`.
@MainActor
public protocol PiholeServiceFactory {
  /// Builds the bare API client for a server, without the temporary-unblock decorator.
  func buildClient(
    config: ServerConfig,
    credential: String,
    session: any HTTPRequestable
  ) throws -> any PiholeAPIProviding

  func buildService(
    config: ServerConfig,
    credential: String,
    session: any HTTPRequestable,
    executionMode: ServiceExecutionMode
  ) throws -> any PiholeServiceProviding
}

public struct ConcretePiholeServiceFactory: PiholeServiceFactory {
  private let authSessionFactory: any AuthSessionFactory
  private let tempUnblockStore: (any TempUnblockStoring)?

  public init(
    authSessionFactory: any AuthSessionFactory,
    tempUnblockStore: (any TempUnblockStoring)?
  ) {
    self.authSessionFactory = authSessionFactory
    self.tempUnblockStore = tempUnblockStore
  }

  public func buildClient(
    config: ServerConfig,
    credential: String,
    session: any HTTPRequestable
  ) throws -> any PiholeAPIProviding {
    guard let url = URL(string: config.url) else {
      fatalError("Invalid URL in ServerConfig: \(config.url)")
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

  public func buildService(
    config: ServerConfig,
    credential: String,
    session: any HTTPRequestable,
    executionMode: ServiceExecutionMode
  ) throws -> any PiholeServiceProviding {
    let raw = try buildClient(config: config, credential: credential, session: session)
    return TemporaryUnblockPiholeServiceDecorator(
      service: raw, storage: tempUnblockStore, executionMode: executionMode
    )
  }
}

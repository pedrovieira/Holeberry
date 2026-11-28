import Foundation

/// Builds an application-facing Pi-hole service for a given server configuration.
///
/// Extracted so `PiholeServerManager` depends on the seam and tests can inject
/// a mock; the production implementation is `ConcretePiholeServiceFactory`.
@MainActor
public protocol PiholeServiceFactory {
  func buildService(
    config: ServerConfig,
    credential: String,
    session: any HTTPRequestable,
    storage: any AppStorageProviding,
    executionMode: ServiceExecutionMode
  ) throws -> any PiholeServiceProviding
}

public struct ConcretePiholeServiceFactory: PiholeServiceFactory {
  private let authSessionFactory: any AuthSessionFactory

  public init(
    authSessionFactory: any AuthSessionFactory
  ) {
    self.authSessionFactory = authSessionFactory
  }

  public func buildService(
    config: ServerConfig,
    credential: String,
    session: any HTTPRequestable,
    storage: any AppStorageProviding,
    executionMode: ServiceExecutionMode
  ) throws -> any PiholeServiceProviding {
    guard let url = URL(string: config.url) else {
      fatalError("Invalid URL in ServerConfig: \(config.url)")
    }

    let raw: any PiholeAPIProviding
    switch config.version {
    case .v6:
      let authSession = try authSessionFactory.makeSession(
        host: url, password: credential, urlSession: session, piHoleVersion: config.version
      )
      raw = PiholeV6Service(
        id: config.id,
        label: config.label,
        url: config.url,
        version: config.version,
        baseURL: url,
        urlSession: session,
        authSession: authSession
      )
    case .v5:
      raw = PiholeV5Service(
        id: config.id,
        label: config.label,
        url: config.url,
        version: config.version,
        baseURL: url,
        session: session,
        apiToken: credential
      )
    }
    return TemporaryUnblockPiholeServiceDecorator(
      service: raw,
      store: TempUnblockRecordStore(serverID: config.id, storage: storage),
      executionMode: executionMode
    )
  }
}

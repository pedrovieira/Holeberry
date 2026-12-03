import Foundation
import HoleberryCore

/// Configurable mock implementing `PiholeServiceFactory` with stub injection and
/// call-count tracking. Without an explicit stub, `buildService` returns a fresh
/// `MockPiholeService` for the requested config, and `buildClient` returns a
/// fresh `MockPiholeAPI`.
@MainActor
public final class MockPiholeServiceFactory: PiholeServiceFactory {
  public var buildServiceStub: (any PiholeServiceProviding)?
  /// Optional per-config handler; takes precedence over `buildServiceStub`.
  public var buildServiceHandler: ((ServerConfig) -> (any PiholeServiceProviding))?
  public var buildServiceError: (any Error)?
  public private(set) var buildServiceCallCount = 0
  public private(set) var buildServiceLastConfig: ServerConfig?
  public private(set) var buildServiceLastCredential: String?
  public private(set) var buildServiceLastSession: (any HTTPRequestable)?

  public var buildClientStub: (any PiholeAPIProviding)?
  /// Optional per-config handler; takes precedence over `buildClientStub`.
  public var buildClientHandler: ((ServerConfig) throws -> (any PiholeAPIProviding))?
  public var buildClientError: (any Error)?
  public private(set) var buildClientCallCount = 0
  public private(set) var buildClientLastConfig: ServerConfig?
  public private(set) var buildClientLastCredential: String?
  public private(set) var buildClientLastSession: (any HTTPRequestable)?

  public init() {}

  public func buildClient(
    config: ServerConfig,
    credential: String,
    session: any HTTPRequestable
  ) throws -> any PiholeAPIProviding {
    buildClientCallCount += 1
    buildClientLastConfig = config
    buildClientLastCredential = credential
    buildClientLastSession = session
    if let buildClientError {
      throw buildClientError
    }
    if let buildClientHandler {
      return try buildClientHandler(config)
    }
    if let buildClientStub {
      return buildClientStub
    }
    return MockPiholeAPI(id: config.id, label: config.label, url: config.url, version: config.version)
  }

  public func buildService(
    config: ServerConfig,
    credential: String,
    session: any HTTPRequestable
  ) throws -> any PiholeServiceProviding {
    buildServiceCallCount += 1
    buildServiceLastConfig = config
    buildServiceLastCredential = credential
    buildServiceLastSession = session
    if let buildServiceError {
      throw buildServiceError
    }
    if let buildServiceHandler {
      return buildServiceHandler(config)
    }
    if let buildServiceStub {
      return buildServiceStub
    }
    return MockPiholeService(id: config.id, url: config.url, version: config.version)
  }
}

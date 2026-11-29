import Foundation

@testable import HoleberryCore

/// Configurable mock implementing `PiholeServiceFactory` with stub injection and
/// call-count tracking. Without an explicit stub, `buildService` returns a fresh
/// `MockPiholeService` for the requested config, and `buildClient` returns a
/// fresh `MockPiholeAPI`.
@MainActor
final class MockPiholeServiceFactory: PiholeServiceFactory {
  var buildServiceStub: (any PiholeServiceProviding)?
  /// Optional per-config handler; takes precedence over `buildServiceStub`.
  var buildServiceHandler: ((ServerConfig) -> (any PiholeServiceProviding))?
  var buildServiceError: (any Error)?
  private(set) var buildServiceExecutionModes: [ServiceExecutionMode] = []
  private(set) var buildServiceCallCount = 0
  private(set) var buildServiceLastConfig: ServerConfig?
  private(set) var buildServiceLastCredential: String?
  private(set) var buildServiceLastStorage: (any AppStorageProviding)?
  private(set) var buildServiceLastSession: (any HTTPRequestable)?

  var buildClientStub: (any PiholeAPIProviding)?
  /// Optional per-config handler; takes precedence over `buildClientStub`.
  var buildClientHandler: ((ServerConfig) -> (any PiholeAPIProviding))?
  var buildClientError: (any Error)?
  private(set) var buildClientCallCount = 0
  private(set) var buildClientLastConfig: ServerConfig?
  private(set) var buildClientLastCredential: String?
  private(set) var buildClientLastSession: (any HTTPRequestable)?

  func buildClient(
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
      return buildClientHandler(config)
    }
    if let buildClientStub {
      return buildClientStub
    }
    return MockPiholeAPI(id: config.id, label: config.label, url: config.url, version: config.version)
  }

  func buildService(
    config: ServerConfig,
    credential: String,
    session: any HTTPRequestable,
    storage: any AppStorageProviding,
    executionMode: ServiceExecutionMode
  ) throws -> any PiholeServiceProviding {
    buildServiceCallCount += 1
    buildServiceExecutionModes.append(executionMode)
    buildServiceLastConfig = config
    buildServiceLastCredential = credential
    buildServiceLastStorage = storage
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

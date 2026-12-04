import Foundation
import HoleberryCore

/// Configurable mock implementing `PiholeServiceFactory` with stub injection and
/// call-count tracking. Without an explicit stub, `buildClient` returns a fresh
/// `MockPiholeAPI`.
@MainActor
public final class MockPiholeServiceFactory: PiholeServiceFactory {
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
}

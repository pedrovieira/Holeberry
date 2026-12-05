import Foundation
import HoleberryCore

/// Configurable mock implementing `DNSClientFactory` with stub injection and
/// call-count tracking. Without an explicit stub, `buildClient` returns a fresh
/// `MockPiholeAPI`.
@MainActor
public final class MockDNSClientFactory: DNSClientFactory {
  package var buildClientStub: (any DNSControlClient)?
  /// Optional per-config handler; takes precedence over `buildClientStub`.
  package var buildClientHandler: ((ServerConfig) throws -> (any DNSControlClient))?
  public var buildClientError: (any Error)?
  public private(set) var buildClientCallCount = 0
  public private(set) var buildClientLastConfig: ServerConfig?
  public private(set) var buildClientLastCredential: String?
  public private(set) var buildClientLastSession: (any HTTPRequestable)?

  public init() {}

  package func buildClient(
    config: ServerConfig,
    credential: String,
    session: any HTTPRequestable
  ) throws -> any DNSControlClient {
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

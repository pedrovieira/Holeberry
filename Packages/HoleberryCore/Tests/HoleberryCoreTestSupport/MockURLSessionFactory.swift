import Foundation
import HoleberryCore

/// Configurable mock implementing `URLSessionFactory` with per-call overrides and
/// call tracking. Without a handler, each call returns a fresh `MockURLSession`.
@MainActor
public final class MockURLSessionFactory: URLSessionFactory {
  public var makeSessionHandler: (@MainActor () -> any HTTPRequestable)?
  public private(set) var makeSessionCallCount = 0
  public private(set) var lastConfiguration: URLSessionConfiguration?
  public private(set) var lastTrustedHosts: Set<String>?
  public private(set) var trustedHostsHistory: [Set<String>] = []

  public init() {}

  public func makeSession(
    configuration: URLSessionConfiguration,
    trustedHosts: Set<String>
  ) -> any HTTPRequestable {
    makeSessionCallCount += 1
    lastConfiguration = configuration
    lastTrustedHosts = trustedHosts
    trustedHostsHistory.append(trustedHosts)
    if let makeSessionHandler {
      return makeSessionHandler()
    }
    return MockURLSession()
  }
}

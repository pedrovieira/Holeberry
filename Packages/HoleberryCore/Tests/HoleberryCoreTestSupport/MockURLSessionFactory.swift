import Foundation
import HoleberryCore

/// Configurable mock implementing `URLSessionFactory` with per-call overrides and
/// call tracking. Without a handler, each call returns a fresh `MockURLSession`.
@MainActor
public final class MockURLSessionFactory: URLSessionFactory {
  public var makeSessionHandler: (@MainActor () -> any HTTPRequestable)?
  public private(set) var makeSessionCallCount = 0
  public private(set) var lastConfiguration: URLSessionConfiguration?
  public private(set) var lastHost: String?
  public private(set) var hostHistory: [String?] = []
  public private(set) var lastPinnedCertificateSHA256: String?
  public private(set) var pinnedCertificateSHA256History: [String?] = []

  public init() {}

  public func makeSession(
    configuration: URLSessionConfiguration,
    host: String?,
    pinnedCertificateSHA256: String?
  ) -> any HTTPRequestable {
    makeSessionCallCount += 1
    lastConfiguration = configuration
    lastHost = host
    hostHistory.append(host)
    lastPinnedCertificateSHA256 = pinnedCertificateSHA256
    pinnedCertificateSHA256History.append(pinnedCertificateSHA256)
    if let makeSessionHandler {
      return makeSessionHandler()
    }
    return MockURLSession()
  }
}

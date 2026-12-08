import Foundation
import HoleberryCore

/// Configurable mock implementing `DomainQueryHistoryReading` with stub
/// injection and call tracking.
@MainActor
public final class MockDomainQueryHistoryReader: DomainQueryHistoryReading {
  public var getDomainQueryHistoryStub: [String: [UUID: Result<DomainQueryHistory, ServerError>]] = [:]
  public var getDomainQueryHistoryHandler:
    (([String], String, DateInterval) async -> [String: [UUID: Result<DomainQueryHistory, ServerError>]])?
  public private(set) var getDomainQueryHistoryCallCount = 0
  public private(set) var getDomainQueryHistoryLastArgs:
    // swiftlint:disable:next large_tuple
    (domains: [String], forClientIP: String, interval: DateInterval)?

  public init() {}

  public func getDomainQueryHistory(
    domains: [String], forClientIP: String, interval: DateInterval
  ) async -> [String: [UUID: Result<DomainQueryHistory, ServerError>]] {
    getDomainQueryHistoryCallCount += 1
    getDomainQueryHistoryLastArgs = (domains, forClientIP, interval)
    if let getDomainQueryHistoryHandler {
      return await getDomainQueryHistoryHandler(domains, forClientIP, interval)
    }
    return getDomainQueryHistoryStub
  }
}

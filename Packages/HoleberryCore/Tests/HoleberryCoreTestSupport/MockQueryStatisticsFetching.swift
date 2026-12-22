import Foundation
import HoleberryCore

/// Configurable mock implementing `QueryStatisticsFetching` with stub injection
/// and call tracking.
@MainActor
public final class MockQueryStatisticsFetching: QueryStatisticsFetching {
  public var fetchStatisticsStub = QueryStatisticsBatch(
    servers: [],
    results: [:],
    observedAt: Date(timeIntervalSince1970: 0)
  )
  public var fetchStatisticsHandler: ((ServerScope, Bool) async -> QueryStatisticsBatch)?
  public private(set) var fetchStatisticsCallCount = 0
  public private(set) var fetchStatisticsLastArgs: (scope: ServerScope, includesHistory: Bool)?

  public init() {}

  public func fetchStatistics(scope: ServerScope, includesHistory: Bool) async -> QueryStatisticsBatch {
    fetchStatisticsCallCount += 1
    fetchStatisticsLastArgs = (scope, includesHistory)
    if let fetchStatisticsHandler { return await fetchStatisticsHandler(scope, includesHistory) }
    return fetchStatisticsStub
  }
}

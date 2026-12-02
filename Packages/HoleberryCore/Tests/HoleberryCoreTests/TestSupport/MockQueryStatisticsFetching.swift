import Foundation

@testable import HoleberryCore

/// Configurable mock implementing `QueryStatisticsFetching` with stub injection
/// and call tracking.
@MainActor
final class MockQueryStatisticsFetching: QueryStatisticsFetching {
  var fetchStatisticsStub = QueryStatisticsBatch(
    servers: [],
    results: [:],
    observedAt: Date(timeIntervalSince1970: 0)
  )
  var fetchStatisticsHandler: ((ServerScope) async -> QueryStatisticsBatch)?
  private(set) var fetchStatisticsCallCount = 0
  private(set) var fetchStatisticsLastArgs: ServerScope?

  func fetchStatistics(scope: ServerScope) async -> QueryStatisticsBatch {
    fetchStatisticsCallCount += 1
    fetchStatisticsLastArgs = scope
    if let fetchStatisticsHandler { return await fetchStatisticsHandler(scope) }
    return fetchStatisticsStub
  }
}

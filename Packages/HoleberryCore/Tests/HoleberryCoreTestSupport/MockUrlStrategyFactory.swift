import Foundation
import HoleberryCore

/// Configurable mock factory that returns a pre-configured mock strategy for any process.
public final class MockUrlStrategyFactory: UrlFetchingStrategyFactory {
  public let mockStrategy: MockBrowserActiveUrlFetchingStrategy

  /// The process passed to the last `strategy(for:)` call.
  public private(set) var strategyLastArgs: BrowserProcess?

  public init(mockStrategy: MockBrowserActiveUrlFetchingStrategy = MockBrowserActiveUrlFetchingStrategy()) {
    self.mockStrategy = mockStrategy
  }

  public func strategy(for process: BrowserProcess) -> any BrowserActiveUrlFetchingStrategy {
    strategyLastArgs = process
    return mockStrategy
  }
}

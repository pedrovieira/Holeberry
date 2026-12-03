import Foundation
import HoleberryCore

/// Configurable mock factory that returns a pre-configured mock strategy for any browser.
public final class MockUrlStrategyFactory: UrlFetchingStrategyFactory {
  public let mockStrategy: MockBrowserActiveUrlFetchingStrategy

  public init(mockStrategy: MockBrowserActiveUrlFetchingStrategy = MockBrowserActiveUrlFetchingStrategy()) {
    self.mockStrategy = mockStrategy
  }

  public func strategy(for browser: Browser) -> any BrowserActiveUrlFetchingStrategy {
    mockStrategy
  }
}

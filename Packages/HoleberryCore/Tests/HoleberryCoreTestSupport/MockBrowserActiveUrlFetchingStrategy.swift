import Foundation
import HoleberryCore

/// Configurable mock implementing `BrowserActiveUrlFetchingStrategy` for unit tests.
public final class MockBrowserActiveUrlFetchingStrategy: BrowserActiveUrlFetchingStrategy, @unchecked Sendable {
  /// The browser this mock was built for.
  public let browser: Browser

  private let lock = NSLock()
  private var stubbedURLStorage: String?
  private var stubbedAccessStateStorage: BrowserAccessState = .allowed
  private var stubbedAccessStateQueueStorage: [BrowserAccessState] = []
  private var requestAccessHandlerStorage: (@Sendable () async -> Void)?
  private var getCurrentURLCallCountStorage = 0
  private var accessStateCallCountStorage = 0
  private var requestAccessCallCountStorage = 0

  /// The URL string to return from `getCurrentURL()`; parsed into a URL by the
  /// mock. `nil` or an unparseable string simulates no URL available.
  public var stubbedURL: String? {
    get { lock.withLock { stubbedURLStorage } }
    set { lock.withLock { stubbedURLStorage = newValue } }
  }

  /// The access state to return from `accessState()` once the queue below is empty.
  public var stubbedAccessState: BrowserAccessState {
    get { lock.withLock { stubbedAccessStateStorage } }
    set { lock.withLock { stubbedAccessStateStorage = newValue } }
  }

  /// Per-call overrides for `accessState()`; each call pops the next value.
  public var stubbedAccessStateQueue: [BrowserAccessState] {
    get { lock.withLock { stubbedAccessStateQueueStorage } }
    set { lock.withLock { stubbedAccessStateQueueStorage = newValue } }
  }

  /// Optional handler awaited by `requestAccess()` after the call is counted.
  /// The lock is not held while the handler runs.
  public var requestAccessHandler: (@Sendable () async -> Void)? {
    get { lock.withLock { requestAccessHandlerStorage } }
    set { lock.withLock { requestAccessHandlerStorage = newValue } }
  }

  /// Tracks how many times `getCurrentURL()` was called.
  public var getCurrentURLCallCount: Int {
    lock.withLock { getCurrentURLCallCountStorage }
  }

  /// Tracks how many times `accessState()` was called.
  public var accessStateCallCount: Int {
    lock.withLock { accessStateCallCountStorage }
  }

  /// Tracks how many times `requestAccess()` was called.
  public var requestAccessCallCount: Int {
    lock.withLock { requestAccessCallCountStorage }
  }

  public init(browser: Browser = .safari) {
    self.browser = browser
  }

  public func getCurrentURL() -> URL? {
    let urlString = lock.withLock {
      getCurrentURLCallCountStorage += 1
      return stubbedURLStorage
    }
    return urlString.flatMap { URL(string: $0) }
  }

  public func accessState() -> BrowserAccessState {
    lock.withLock {
      accessStateCallCountStorage += 1
      if !stubbedAccessStateQueueStorage.isEmpty {
        return stubbedAccessStateQueueStorage.removeFirst()
      }
      return stubbedAccessStateStorage
    }
  }

  public func requestAccess() async {
    let handler = lock.withLock {
      requestAccessCallCountStorage += 1
      // Leaves the queue untouched: a real dialog's outcome would surface on
      // the next `accessState` probe, which is what the queue models.
      return requestAccessHandlerStorage
    }
    await handler?()
  }
}

import Foundation
import HoleberryCore

public final class MockURLSession: HTTPRequestable, @unchecked Sendable {
  /// A handler can throw `Mismatch.declined` to decline a request without
  /// consuming itself; `data(for:)` then tries the next handler in the queue.
  public enum Mismatch: Error {
    case declined
  }

  /// Queue of response handlers. Each `data(for:)` call pops the next one,
  /// unless it declines the request.
  public var handlers: [(URLRequest) throws -> (Data, HTTPURLResponse)] = []
  /// Optional asynchronous handler for holding a request across concurrent callers.
  public var asyncHandler: (@MainActor (URLRequest) async throws -> (Data, HTTPURLResponse))?

  /// All requests made through this session, in order — for post-call verification.
  public private(set) var requests: [URLRequest] = []

  /// Tracks how many times `invalidateAndCancel` was called.
  private var invalidateCountStorage = 0
  public var invalidateAndCancelCallCount: Int {
    lock.withLock { invalidateCountStorage }
  }

  /// Ordered completion events: a request method is recorded when its response
  /// (or error) is produced, then `invalidate` when the transport is released.
  private var eventStorage: [String] = []
  public var events: [String] {
    lock.withLock { eventStorage }
  }

  private let lock = NSLock()

  public init() {}

  /// Runs on the main actor so concurrent callers (e.g. the 254 parallel subnet
  /// checks in `PiholeDiscoveryService`) serialize their state access instead of
  /// racing on `requests`/`handlers`, and so handler closures — which capture
  /// `@MainActor` test state — always execute on the main actor.
  @MainActor
  public func data(for request: URLRequest) async throws -> (Data, URLResponse) {
    requests.append(request)
    defer {
      lock.withLock { eventStorage.append(request.httpMethod ?? "?") }
    }
    if let asyncHandler {
      return try await asyncHandler(request)
    }
    let initialCount = handlers.count
    var tried = 0
    while tried < initialCount {
      let handler = handlers.removeFirst()
      tried += 1
      do {
        let (data, response) = try handler(request)
        return (data, response)
      } catch Mismatch.declined {
        // Handler does not serve this request — keep it for a later one.
        handlers.append(handler)
      }
    }
    // No handler served the request (all declined or queue exhausted):
    // behave like an unreachable host, matching production `URLSession` behavior.
    throw URLError(.notConnectedToInternet)
  }

  public func invalidateAndCancel() {
    lock.withLock {
      invalidateCountStorage += 1
      eventStorage.append("invalidate")
    }
  }
}

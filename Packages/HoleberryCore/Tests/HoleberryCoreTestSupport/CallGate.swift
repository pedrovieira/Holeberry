import Foundation

/// Holds an async test call until the test releases it.
///
/// Use inside mock handlers to keep a call in flight while the test changes the
/// connection. Releasing resumes waiters in FIFO order.
@MainActor
public final class CallGate {
  private var waiters: [CheckedContinuation<Void, Never>] = []

  public init() {}

  public var waitingCount: Int { waiters.count }

  public func wait() async {
    await withCheckedContinuation { waiters.append($0) }
  }

  public func releaseFirst() {
    guard !waiters.isEmpty else { return }
    waiters.removeFirst().resume()
  }

  public func releaseAll() {
    let pending = waiters
    waiters.removeAll()
    for continuation in pending { continuation.resume() }
  }
}

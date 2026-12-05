import Foundation

/// Holds an async test call until the test releases it.
///
/// Use inside mock handlers to keep a call in flight while the test changes the
/// connection. Releasing resumes waiters in FIFO order.
@MainActor
public final class CallGate {
  private enum Waiter {
    case plain(CheckedContinuation<Void, Never>)
    case cancellable(CheckedContinuation<Void, any Error>)

    func resume() {
      switch self {
      case .plain(let continuation):
        continuation.resume()
      case .cancellable(let continuation):
        continuation.resume()
      }
    }
  }

  private var waiters: [(id: UUID, waiter: Waiter)] = []

  public init() {}

  public var waitingCount: Int { waiters.count }

  public func wait() async {
    let id = UUID()
    await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
      waiters.append((id: id, waiter: .plain(continuation)))
    }
  }

  /// Like `wait()`, but throws `CancellationError` when cancelled.
  public func waitCancellable() async throws {
    let id = UUID()
    try await withTaskCancellationHandler {
      try Task.checkCancellation()
      try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, any Error>) in
        waiters.append((id: id, waiter: .cancellable(continuation)))
      }
    } onCancel: {
      Task { @MainActor in
        guard let index = self.waiters.firstIndex(where: { $0.id == id }) else { return }
        switch self.waiters.remove(at: index).waiter {
        case .cancellable(let continuation):
          continuation.resume(throwing: CancellationError())
        case .plain(let continuation):
          continuation.resume()
        }
      }
    }
  }

  public func releaseFirst() {
    guard !waiters.isEmpty else { return }
    waiters.removeFirst().waiter.resume()
  }

  public func releaseAll() {
    let pending = waiters
    waiters.removeAll()
    for entry in pending { entry.waiter.resume() }
  }
}

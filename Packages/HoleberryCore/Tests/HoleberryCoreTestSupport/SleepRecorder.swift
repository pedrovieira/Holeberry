import Foundation

/// A controllable sleeper for tests: records every sleep call and parks it until
/// the test resumes or cancels it.
///
/// Use it as the injected sleeper (`sleep: recorder.sleep`) so async work can be
/// stepped without real time. Sleep calls made before the test asks for them are
/// buffered, and task cancellation ends a parked sleep like production does.
@MainActor
public final class SleepRecorder {
  /// One recorded sleep call, still parked until the test resumes or cancels it.
  public struct PendingSleep: Sendable {
    public let duration: TimeInterval
    private let handle: Handle

    init(duration: TimeInterval, handle: Handle) {
      self.duration = duration
      self.handle = handle
    }

    /// Resumes the sleeping task normally.
    @MainActor
    public func resume() {
      handle.resume()
    }

    /// Resumes the sleeping task by throwing `CancellationError`.
    @MainActor
    public func cancel() {
      handle.cancel()
    }
  }

  @MainActor
  final class Handle {
    private var continuation: CheckedContinuation<Void, any Error>?

    init(_ continuation: CheckedContinuation<Void, any Error>) {
      self.continuation = continuation
    }

    func resume() {
      guard let continuation else { return }
      self.continuation = nil
      continuation.resume()
    }

    func cancel() {
      guard let continuation else { return }
      self.continuation = nil
      continuation.resume(throwing: CancellationError())
    }
  }

  /// Holds the stream's only iterator off the main actor so awaiting the next
  /// event does not send the non-`Sendable` iterator across an isolation boundary.
  private final class StreamBuffer: @unchecked Sendable {
    private var iterator: AsyncStream<PendingSleep>.Iterator

    init(_ stream: AsyncStream<PendingSleep>) {
      iterator = stream.makeAsyncIterator()
    }

    func next() async -> PendingSleep? {
      await iterator.next()
    }
  }

  /// Number of `sleep` calls made so far.
  public private(set) var callCount = 0

  private let continuation: AsyncStream<PendingSleep>.Continuation
  private let buffer: StreamBuffer
  private var parked: [UUID: Handle] = [:]

  public init() {
    let (stream, continuation) = AsyncStream.makeStream(of: PendingSleep.self)
    self.continuation = continuation
    buffer = StreamBuffer(stream)
  }

  /// A sleep that parks until the test resumes or cancels it.
  public func sleep(_ duration: TimeInterval) async throws {
    callCount += 1
    let id = UUID()
    try await withTaskCancellationHandler {
      try Task.checkCancellation()
      try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, any Error>) in
        let handle = Handle(continuation)
        parked[id] = handle
        self.continuation.yield(PendingSleep(duration: duration, handle: handle))
      }
    } onCancel: {
      Task { @MainActor in
        self.parked.removeValue(forKey: id)?.cancel()
      }
    }
    parked.removeValue(forKey: id)
  }

  /// Suspends until the next `sleep` call is made, then returns it, still parked.
  /// The recorder is a single-consumer event source: call this sequentially.
  public func nextSleep() async -> PendingSleep {
    guard let pending = await buffer.next() else {
      fatalError("SleepRecorder's stream ended unexpectedly")
    }
    return pending
  }

  /// Resumes every parked sleep with `CancellationError`. Call in `defer` so no continuation leaks.
  public func cancelAll() {
    let handles = Array(parked.values)
    parked.removeAll()
    for handle in handles {
      handle.cancel()
    }
  }
}

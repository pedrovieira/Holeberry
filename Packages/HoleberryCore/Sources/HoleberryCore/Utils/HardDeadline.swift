import Foundation

/// Runs `operation` and returns when it ends or when `seconds` pass, whichever
/// comes first. Returns `true` when the operation ended first.
///
/// At the deadline the operation is cancelled but not awaited, so an operation
/// that ignores cancellation keeps running in the background. A task group
/// cannot do this: it waits for every child. Use it only when the caller must
/// continue, for example at quit. Cancelling the caller has no effect.
@MainActor
public func runWithHardDeadline(
  seconds: TimeInterval,
  sleep: @escaping @MainActor (TimeInterval) async throws -> Void = { try await sleepForSeconds($0) },
  operation: @escaping @MainActor () async -> Void
) async -> Bool {
  let state = HardDeadlineState()
  return await state.run(seconds: seconds, sleep: sleep, operation: operation)
}

@MainActor
private final class HardDeadlineState {
  private var continuation: CheckedContinuation<Bool, Never>?
  private var operationTask: Task<Void, Never>?
  private var timerTask: Task<Void, Never>?

  func run(
    seconds: TimeInterval,
    sleep: @escaping @MainActor (TimeInterval) async throws -> Void,
    operation: @escaping @MainActor () async -> Void
  ) async -> Bool {
    await withCheckedContinuation { continuation in
      self.continuation = continuation
      operationTask = Task {
        await operation()
        self.end(finished: true)
      }
      timerTask = Task {
        try? await sleep(seconds)
        self.end(finished: false)
      }
    }
  }

  private func end(finished: Bool) {
    guard let continuation else { return }
    self.continuation = nil
    operationTask?.cancel()
    timerTask?.cancel()
    continuation.resume(returning: finished)
  }
}

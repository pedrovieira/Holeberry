import Foundation
import Testing

@testable import HoleberryCore

@Suite("Throwing timeout")
struct ThrowingTimeoutTests {
  @Test("row 34: the operation result wins and the sleep is cancelled")
  func operationResultWins() async throws {
    let sleepCancelled = Flag()
    let sleep: @Sendable (TimeInterval) async throws -> Void = { _ in
      await waitForCancellation()
      await sleepCancelled.set()
    }

    let result = try await withThrowingTimeout(seconds: 10, sleep: sleep) { 42 }

    #expect(result == 42)
    #expect(await sleepCancelled.value)
  }

  @Test("row 35: the sleep wins and the operation sees cancellation")
  func sleepWins() async throws {
    let started = StartSignal()
    let operationCancelled = Flag()
    let sleep: @Sendable (TimeInterval) async throws -> Void = { _ in
      await started.wait()
    }

    await #expect(throws: TimeoutError.self) {
      try await withThrowingTimeout(seconds: 10, sleep: sleep) {
        await started.signal()
        await waitForCancellation()
        await operationCancelled.set()
        return 0
      }
    }

    #expect(await operationCancelled.value)
  }

  @Test("row 36: an operation error is rethrown")
  func operationErrorWins() async throws {
    let sleep: @Sendable (TimeInterval) async throws -> Void = { _ in
      await waitForCancellation()
    }
    let operation: @MainActor @Sendable () async throws -> Int = {
      throw ServerError.unauthorized
    }

    await #expect(throws: ServerError.unauthorized) {
      try await withThrowingTimeout(seconds: 10, sleep: sleep, operation: operation)
    }
  }

  @Test("row 37: the sleep receives the timeout in seconds")
  func sleepReceivesSeconds() async throws {
    let recorder = SleepRecorder()
    let sleep: @Sendable (TimeInterval) async throws -> Void = { seconds in
      await recorder.record(seconds)
    }
    let operation: @MainActor @Sendable () async throws -> Int = {
      await waitForCancellation()
      return 0
    }

    await #expect(throws: TimeoutError.self) {
      try await withThrowingTimeout(seconds: 10, sleep: sleep, operation: operation)
    }

    #expect(await recorder.values == [10])
  }

  @Test("row 38: TimeoutError describes itself")
  func errorDescription() {
    #expect(TimeoutError().localizedDescription == "Timed out")
  }
}

private func waitForCancellation() async {
  let (stream, continuation) = AsyncStream<Void>.makeStream()
  defer { continuation.finish() }
  for await _ in stream {}
}

private actor Flag {
  private(set) var value = false

  func set() {
    value = true
  }
}

private actor SleepRecorder {
  private(set) var values: [TimeInterval] = []

  func record(_ seconds: TimeInterval) {
    values.append(seconds)
  }
}

private actor StartSignal {
  private var started = false
  private var waiter: CheckedContinuation<Void, Never>?

  func signal() {
    started = true
    waiter?.resume()
    waiter = nil
  }

  func wait() async {
    if started { return }
    await withCheckedContinuation { continuation in
      waiter = continuation
    }
  }
}

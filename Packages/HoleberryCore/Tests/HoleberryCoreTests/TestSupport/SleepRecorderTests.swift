import Foundation
import HoleberryCoreTestSupport
import Testing

@MainActor
@Suite("SleepRecorder")
struct SleepRecorderTests {
  @Test("a sleep made before nextSleep is buffered")
  func buffersEarlySleep() async throws {
    let recorder = SleepRecorder()
    defer { recorder.cancelAll() }
    let sleeping = Task { try await recorder.sleep(1.5) }

    let pending = await recorder.nextSleep()

    #expect(pending.duration == 1.5)
    #expect(recorder.callCount == 1)
    pending.resume()
    try await sleeping.value
  }

  @Test("resume releases a parked sleep")
  func resumeReleasesSleep() async throws {
    let recorder = SleepRecorder()
    let sleeping = Task { try await recorder.sleep(2) }

    let pending = await recorder.nextSleep()
    pending.resume()

    try await sleeping.value
    #expect(recorder.callCount == 1)
  }

  @Test("cancel throws CancellationError from the sleeping task")
  func cancelThrowsCancellation() async {
    let recorder = SleepRecorder()
    let sleeping = Task { try await recorder.sleep(3) }

    let pending = await recorder.nextSleep()
    pending.cancel()

    await #expect(throws: CancellationError.self) { try await sleeping.value }
  }

  @Test("task cancellation releases a parked sleep")
  func taskCancellationReleasesSleep() async {
    let recorder = SleepRecorder()
    let sleeping = Task { try await recorder.sleep(4) }

    _ = await recorder.nextSleep()
    sleeping.cancel()

    await #expect(throws: CancellationError.self) { try await sleeping.value }
  }

  @Test("cancelAll releases every parked sleep")
  func cancelAllReleasesEverySleep() async {
    let recorder = SleepRecorder()
    let first = Task { try await recorder.sleep(5) }
    let second = Task { try await recorder.sleep(6) }

    _ = await recorder.nextSleep()
    _ = await recorder.nextSleep()
    recorder.cancelAll()

    await #expect(throws: CancellationError.self) { try await first.value }
    await #expect(throws: CancellationError.self) { try await second.value }
    #expect(recorder.callCount == 2)
  }
}

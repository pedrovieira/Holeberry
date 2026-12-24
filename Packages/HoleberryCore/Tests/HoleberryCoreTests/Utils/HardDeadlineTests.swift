import Foundation
import HoleberryCoreTestSupport
import Testing

@testable import HoleberryCore

@MainActor
@Suite("Hard deadline")
struct HardDeadlineTests {
  @Test("returns true and cancels the timer when the operation ends first", .timeLimit(.minutes(1)))
  func returnsTrueWhenOperationEndsFirst() async {
    let sleeper = SleepRecorder()
    defer { sleeper.cancelAll() }
    let gate = CallGate()
    let timerCancelled = CompletionFlag()
    let run = Task {
      await runWithHardDeadline(
        seconds: 5,
        sleep: { seconds in
          do {
            try await sleeper.sleep(seconds)
          } catch {
            timerCancelled.isSet = true
            throw error
          }
        },
        operation: { await gate.wait() }
      )
    }
    let timer = await sleeper.nextSleep()
    #expect(timer.duration == 5)
    await waitUntil { gate.waitingCount == 1 }
    gate.releaseAll()
    #expect(await run.value == true)
    await waitUntil { timerCancelled.isSet }
  }

  @Test("returns true for work that does not suspend", .timeLimit(.minutes(1)))
  func returnsAtOnceForWorkThatDoesNotSuspend() async {
    let sleeper = SleepRecorder()
    defer { sleeper.cancelAll() }
    #expect(await runWithHardDeadline(seconds: 5, sleep: sleeper.sleep, operation: {}) == true)
  }

  @Test("returns false at the deadline when the operation ignores cancellation", .timeLimit(.minutes(1)))
  func returnsAtDeadlineWhenOperationNeverEnds() async {
    let sleeper = SleepRecorder()
    defer { sleeper.cancelAll() }
    let gate = CallGate()
    defer { gate.releaseAll() }
    let returned = CompletionFlag()
    var result: Bool?
    let run = Task {
      result = await runWithHardDeadline(seconds: 5, sleep: sleeper.sleep, operation: { await gate.wait() })
      returned.isSet = true
    }
    let timer = await sleeper.nextSleep()
    await waitUntil { gate.waitingCount == 1 }
    await settle()
    #expect(returned.isSet == false)
    timer.resume()
    await waitUntil { returned.isSet }
    #expect(result == false)
    #expect(gate.waitingCount == 1, "the operation must still be running")
    gate.releaseAll()
    await settle()
    await run.value
  }

  @Test("cancels the operation at the deadline", .timeLimit(.minutes(1)))
  func cancelsOperationAtDeadline() async {
    let sleeper = SleepRecorder()
    defer { sleeper.cancelAll() }
    let gate = CallGate()
    let operationCancelled = CompletionFlag()
    let run = Task {
      await runWithHardDeadline(
        seconds: 5,
        sleep: sleeper.sleep,
        operation: {
          do {
            try await gate.waitCancellable()
          } catch {
            operationCancelled.isSet = true
          }
        }
      )
    }
    let timer = await sleeper.nextSleep()
    await waitUntil { gate.waitingCount == 1 }
    timer.resume()
    #expect(await run.value == false)
    await waitUntil { operationCancelled.isSet }
  }

  @Test("returns once when both sides end in the same turn", .timeLimit(.minutes(1)))
  func returnsOnceWhenBothSidesEndTogether() async {
    let sleeper = SleepRecorder()
    defer { sleeper.cancelAll() }
    let gate = CallGate()
    let run = Task {
      await runWithHardDeadline(seconds: 5, sleep: sleeper.sleep, operation: { await gate.wait() })
    }
    let timer = await sleeper.nextSleep()
    await waitUntil { gate.waitingCount == 1 }
    timer.resume()
    gate.releaseAll()
    // Either side may win. A second resume of the continuation would crash here.
    _ = await run.value
    await settle()
  }
}

import Foundation
import HoleberryCoreTestSupport
import Testing

@testable import HoleberryCore

/// Deterministic tests for the production `TaskPollScheduler` loop.
///
/// The injected sleeper records each sleep; the tests step the loop by resuming
/// sleeps, so no wall-clock time passes. Every test stops its scheduler so no
/// loop task outlives the test.
@MainActor
@Suite("TaskPollScheduler")
struct TaskPollSchedulerTests {
  @Test("isRunning is false before start")
  func notRunningInitially() {
    let scheduler = TaskPollScheduler()
    #expect(scheduler.isRunning == false)
  }

  @Test("stop when not running is a safe no-op")
  func stopWhenNotRunningIsSafe() {
    let scheduler = TaskPollScheduler()
    scheduler.stop()
    #expect(scheduler.isRunning == false)
  }

  @Test("onTick fires immediately, before the interval elapses", .timeLimit(.minutes(1)))
  func ticksImmediatelyOnStart() async {
    let sleeper = SleepRecorder()
    defer { sleeper.cancelAll() }
    let scheduler = TaskPollScheduler(sleep: sleeper.sleep)
    defer { scheduler.stop() }
    var tickCount = 0
    scheduler.start(interval: 0.2) { tickCount += 1 }

    // The loop ticks first and only then asks to sleep, so receiving the first
    // sleep proves the first tick already ran.
    let first = await sleeper.nextSleep()
    #expect(tickCount == 1)
    #expect(first.duration == 0.2)
  }

  @Test("onTick repeats at the configured interval", .timeLimit(.minutes(1)))
  func ticksRepeatedlyAtInterval() async {
    let sleeper = SleepRecorder()
    defer { sleeper.cancelAll() }
    let scheduler = TaskPollScheduler(sleep: sleeper.sleep)
    defer { scheduler.stop() }
    var tickCount = 0
    scheduler.start(interval: 0.05) { tickCount += 1 }
    #expect(scheduler.isRunning == true)

    let first = await sleeper.nextSleep()
    #expect(first.duration == 0.05)
    first.resume()
    let second = await sleeper.nextSleep()
    #expect(second.duration == 0.05)
    second.resume()
    let third = await sleeper.nextSleep()
    #expect(third.duration == 0.05)
    #expect(tickCount == 3)
    // A loop without a sleep would tick more often than it sleeps.
    #expect(sleeper.callCount == tickCount)
  }

  @Test("stop cancels further ticks", .timeLimit(.minutes(1)))
  func stopCancelsFurtherTicks() async {
    let sleeper = SleepRecorder()
    defer { sleeper.cancelAll() }
    let scheduler = TaskPollScheduler(sleep: sleeper.sleep)
    defer { scheduler.stop() }
    var tickCount = 0
    scheduler.start(interval: 0.05) { tickCount += 1 }

    let pending = await sleeper.nextSleep()
    scheduler.stop()
    #expect(tickCount == 1)
    #expect(scheduler.isRunning == false)

    // Release the parked sleep: only the cancellation above may stop the loop.
    pending.resume()
    await settle()
    #expect(tickCount == 1)
  }

  @Test("start replaces the previous loop", .timeLimit(.minutes(1)))
  func startReplacesPreviousLoop() async {
    let sleeper = SleepRecorder()
    defer { sleeper.cancelAll() }
    let scheduler = TaskPollScheduler(sleep: sleeper.sleep)
    defer { scheduler.stop() }
    var tickCount = 0

    // Fast loop first, then a slow loop. If the first loop were not replaced, it
    // would keep ticking every 0.05s; the replacement must cancel it.
    scheduler.start(interval: 0.05) { tickCount += 1 }
    scheduler.start(interval: 5.0) { tickCount += 1 }

    let next = await sleeper.nextSleep()
    #expect(next.duration == 5.0)
    #expect(tickCount == 1)
    await settle()
    #expect(tickCount == 1)
  }
}

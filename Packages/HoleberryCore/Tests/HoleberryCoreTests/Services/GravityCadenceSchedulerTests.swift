import Defaults
import Foundation
import HoleberryCore
import HoleberryCoreTestSupport
import Testing

/// Mutable test clock so tests can advance time deterministically.
@MainActor
private final class TestClock {
  var now = Date(timeIntervalSince1970: 1_700_000_000)
}

/// Resumable sleep hook: records requested intervals and suspends until the
/// test fires the continuation.
@MainActor
private final class SleepSpy {
  private(set) var intervals: [TimeInterval] = []
  private var continuations: [CheckedContinuation<Void, Never>] = []

  func callAsFunction(_ interval: TimeInterval) async {
    intervals.append(interval)
    await withCheckedContinuation { continuations.append($0) }
  }

  func fireNext() {
    continuations.removeFirst().resume()
  }
}

/// Suspending trigger stub: records calls and completes on demand.
@MainActor
private final class TriggerStub {
  private(set) var callCount = 0
  private var completers: [CheckedContinuation<[UUID: GravityUpdateOutcome], Never>] = []
  var outcome: [UUID: GravityUpdateOutcome] = [:]

  func call() async -> [UUID: GravityUpdateOutcome] {
    callCount += 1
    return await withCheckedContinuation { completers.append($0) }
  }

  func completeNext() {
    completers.removeFirst().resume(returning: outcome)
  }
}

@Suite("GravityCadenceScheduler", .serialized)
@MainActor
struct GravityCadenceSchedulerTests {
  private let clock = TestClock()

  private func makeScheduler(
    suite: UserDefaults,
    sleep: SleepSpy,
    trigger: TriggerStub,
    reachability: any NetworkReachabilityMonitoring = MockNetworkReachabilityMonitor(),
    outcomes: @escaping @MainActor ([UUID: GravityUpdateOutcome]) -> Void = { _ in }
  ) -> LiveGravityCadenceScheduler {
    LiveGravityCadenceScheduler(
      defaultsSuite: suite,
      reachability: reachability,
      now: { [clock] in clock.now },
      sleep: { await sleep($0) },
      triggerUpdate: { await trigger.call() },
      onOutcomes: { outcomes($0) }
    )
  }

  @Test("Never is a no-op: no trigger, no nextDue, no timer")
  func neverIsNoOp() {
    let suite = TestDefaults.makeSuite()
    let sleep = SleepSpy()
    let trigger = TriggerStub()
    let scheduler = makeScheduler(suite: suite, sleep: sleep, trigger: trigger)

    scheduler.start()
    scheduler.checkNow()
    scheduler.cadenceDidChange()

    #expect(trigger.callCount == 0)
    #expect(Defaults[.gravityUpdateNextDue(suite: suite)] == nil)
    #expect(sleep.intervals.isEmpty)
  }

  @Test("Enabling a cadence sets nextDue one interval out and arms the timer; no immediate run")
  func enablingArmsWithoutRunning() async {
    let suite = TestDefaults.makeSuite()
    let sleep = SleepSpy()
    let trigger = TriggerStub()
    let scheduler = makeScheduler(suite: suite, sleep: sleep, trigger: trigger)

    Defaults[.gravityUpdateCadence(suite: suite)] = .every6Hours
    scheduler.cadenceDidChange()

    // The armed one-shot resumes asynchronously on the main actor; yield until it arms.
    await waitUntil { sleep.intervals == [6 * 3600] }

    #expect(trigger.callCount == 0)
    #expect(Defaults[.gravityUpdateNextDue(suite: suite)] == clock.now.addingTimeInterval(6 * 3600))
    #expect(sleep.intervals == [6 * 3600])
  }

  @Test("Past due triggers exactly once and anchors nextDue to now")
  func catchUpOnce() async {
    let suite = TestDefaults.makeSuite()
    let sleep = SleepSpy()
    let trigger = TriggerStub()
    let scheduler = makeScheduler(suite: suite, sleep: sleep, trigger: trigger)

    Defaults[.gravityUpdateCadence(suite: suite)] = .daily
    Defaults[.gravityUpdateNextDue(suite: suite)] = clock.now.addingTimeInterval(-3 * 24 * 3600)
    scheduler.start()
    // Wait for the spawned update task to reach the trigger point before completing it.
    await waitUntil { trigger.callCount == 1 }
    trigger.completeNext()
    await waitUntil {
      Defaults[.gravityUpdateNextDue(suite: suite)] == clock.now.addingTimeInterval(24 * 3600)
    }

    #expect(trigger.callCount == 1)
  }

  @Test("nextDue advances even when the update fails, and outcomes are reported")
  func failureAdvancesNextDue() async {
    let suite = TestDefaults.makeSuite()
    let sleep = SleepSpy()
    let trigger = TriggerStub()
    trigger.outcome = [UUID(): .failed(.network("unreachable"))]
    var reported: [UUID: GravityUpdateOutcome] = [:]
    let scheduler = makeScheduler(
      suite: suite,
      sleep: sleep,
      trigger: trigger,
      outcomes: { reported = $0 }
    )

    Defaults[.gravityUpdateCadence(suite: suite)] = .weekly
    Defaults[.gravityUpdateNextDue(suite: suite)] = clock.now.addingTimeInterval(-1)
    scheduler.checkNow()
    // Wait for the spawned update task to reach the trigger point before completing it.
    await waitUntil { trigger.callCount == 1 }
    trigger.completeNext()
    await waitUntil { reported.count == 1 }

    #expect(Defaults[.gravityUpdateNextDue(suite: suite)] == clock.now.addingTimeInterval(7 * 24 * 3600))
  }

  @Test("Changing cadence recomputes nextDue from the new interval; Never clears")
  func cadenceChangeRecomputes() async {
    let suite = TestDefaults.makeSuite()
    let sleep = SleepSpy()
    let trigger = TriggerStub()
    let scheduler = makeScheduler(suite: suite, sleep: sleep, trigger: trigger)

    Defaults[.gravityUpdateCadence(suite: suite)] = .every6Hours
    scheduler.cadenceDidChange()
    Defaults[.gravityUpdateCadence(suite: suite)] = .weekly
    scheduler.cadenceDidChange()

    // Yield until the newest armed one-shot records its interval.
    await waitUntil { sleep.intervals.last == TimeInterval(7 * 24 * 3600) }

    #expect(Defaults[.gravityUpdateNextDue(suite: suite)] == clock.now.addingTimeInterval(7 * 24 * 3600))
    #expect(sleep.intervals.last == TimeInterval(7 * 24 * 3600))

    Defaults[.gravityUpdateCadence(suite: suite)] = .never
    scheduler.cadenceDidChange()
    #expect(Defaults[.gravityUpdateNextDue(suite: suite)] == nil)
  }

  @Test("checkNow while an update is in flight does not trigger a duplicate")
  func reentrancy() async {
    let suite = TestDefaults.makeSuite()
    let sleep = SleepSpy()
    let trigger = TriggerStub()
    let scheduler = makeScheduler(suite: suite, sleep: sleep, trigger: trigger)

    Defaults[.gravityUpdateCadence(suite: suite)] = .daily
    Defaults[.gravityUpdateNextDue(suite: suite)] = clock.now.addingTimeInterval(-1)
    scheduler.checkNow()
    // Wait for the spawned update task to reach the trigger point before checking re-entrancy.
    await waitUntil { trigger.callCount == 1 }
    scheduler.checkNow()  // in flight — must be a no-op
    #expect(trigger.callCount == 1)
    trigger.completeNext()
    await waitUntil {
      Defaults[.gravityUpdateNextDue(suite: suite)] == clock.now.addingTimeInterval(24 * 3600)
    }
  }

  @Test("Mid-flight cadence change to weekly wins; completed run does not clobber nextDue")
  func midFlightChangeToWeekly() async {
    let suite = TestDefaults.makeSuite()
    let sleep = SleepSpy()
    let trigger = TriggerStub()
    var reported = false
    let scheduler = makeScheduler(
      suite: suite,
      sleep: sleep,
      trigger: trigger,
      outcomes: { _ in reported = true }
    )

    Defaults[.gravityUpdateCadence(suite: suite)] = .daily
    Defaults[.gravityUpdateNextDue(suite: suite)] = clock.now.addingTimeInterval(-1)
    scheduler.checkNow()
    // Wait for the spawned update task to reach the trigger point.
    await waitUntil { trigger.callCount == 1 }
    // User changes the cadence while the update is in flight.
    Defaults[.gravityUpdateCadence(suite: suite)] = .weekly
    scheduler.cadenceDidChange()
    trigger.completeNext()
    await waitUntil { reported }

    #expect(Defaults[.gravityUpdateNextDue(suite: suite)] == clock.now.addingTimeInterval(7 * 24 * 3600))
    #expect(trigger.callCount == 1)
  }

  @Test("Mid-flight change to Never clears nextDue; completed run does not restore it")
  func midFlightChangeToNever() async {
    let suite = TestDefaults.makeSuite()
    let sleep = SleepSpy()
    let trigger = TriggerStub()
    var reported = false
    let scheduler = makeScheduler(
      suite: suite,
      sleep: sleep,
      trigger: trigger,
      outcomes: { _ in reported = true }
    )

    Defaults[.gravityUpdateCadence(suite: suite)] = .daily
    Defaults[.gravityUpdateNextDue(suite: suite)] = clock.now.addingTimeInterval(-1)
    scheduler.checkNow()
    // Wait for the spawned update task to reach the trigger point.
    await waitUntil { trigger.callCount == 1 }
    // User disables the cadence while the update is in flight.
    Defaults[.gravityUpdateCadence(suite: suite)] = .never
    scheduler.cadenceDidChange()
    trigger.completeNext()
    await waitUntil { reported }

    #expect(Defaults[.gravityUpdateNextDue(suite: suite)] == nil)
    #expect(trigger.callCount == 1)
  }

  @Test("Firing the armed one-shot runs the due check")
  func armedTimerFires() async {
    let suite = TestDefaults.makeSuite()
    let sleep = SleepSpy()
    let trigger = TriggerStub()
    let scheduler = makeScheduler(suite: suite, sleep: sleep, trigger: trigger)

    Defaults[.gravityUpdateCadence(suite: suite)] = .every12Hours
    scheduler.cadenceDidChange()
    clock.now = clock.now.addingTimeInterval(12 * 3600)
    // Yield until the armed one-shot reaches the sleep point before firing it.
    await waitUntil { sleep.intervals.count == 1 }
    sleep.fireNext()
    await waitUntil { trigger.callCount == 1 }
    trigger.completeNext()
    await waitUntil {
      Defaults[.gravityUpdateNextDue(suite: suite)] == clock.now.addingTimeInterval(12 * 3600)
    }
  }

  @Test("a due update does not run while offline")
  func dueUpdateDoesNotRunWhileOffline() async {
    let suite = TestDefaults.makeSuite()
    let sleep = SleepSpy()
    let trigger = TriggerStub()
    let reachability = MockNetworkReachabilityMonitor(isConnected: false)
    let scheduler = makeScheduler(
      suite: suite,
      sleep: sleep,
      trigger: trigger,
      reachability: reachability
    )
    let due = clock.now.addingTimeInterval(-1)
    Defaults[.gravityUpdateCadence(suite: suite)] = .daily
    Defaults[.gravityUpdateNextDue(suite: suite)] = due

    scheduler.checkNow()
    await settle()

    #expect(trigger.callCount == 0)
    #expect(Defaults[.gravityUpdateNextDue(suite: suite)] == due)
  }

  @Test("the network returning runs a due update")
  func networkReturningRunsDueUpdate() async {
    let suite = TestDefaults.makeSuite()
    let sleep = SleepSpy()
    let trigger = TriggerStub()
    let reachability = MockNetworkReachabilityMonitor(isConnected: false)
    let scheduler = makeScheduler(
      suite: suite,
      sleep: sleep,
      trigger: trigger,
      reachability: reachability
    )
    Defaults[.gravityUpdateCadence(suite: suite)] = .daily
    Defaults[.gravityUpdateNextDue(suite: suite)] = clock.now.addingTimeInterval(-1)
    trigger.outcome = [UUID(): .succeeded]
    scheduler.start()
    await settle()
    #expect(trigger.callCount == 0)

    reachability.send(.available)
    await waitUntil { trigger.callCount == 1 }
    trigger.completeNext()
    await waitUntil {
      Defaults[.gravityUpdateNextDue(suite: suite)] == clock.now.addingTimeInterval(24 * 3600)
    }

    #expect(trigger.callCount == 1)
  }

  @Test("the network returning does not run an update that is not due")
  func networkReturningDoesNotRunNotDueUpdate() async {
    let suite = TestDefaults.makeSuite()
    let sleep = SleepSpy()
    let trigger = TriggerStub()
    let reachability = MockNetworkReachabilityMonitor(isConnected: false)
    let scheduler = makeScheduler(
      suite: suite,
      sleep: sleep,
      trigger: trigger,
      reachability: reachability
    )
    Defaults[.gravityUpdateCadence(suite: suite)] = .daily
    Defaults[.gravityUpdateNextDue(suite: suite)] = clock.now.addingTimeInterval(6 * 3600)
    scheduler.start()
    await settle()

    reachability.send(.available)
    await settle()

    #expect(trigger.callCount == 0)
  }

  @Test("a network loss that fails every server keeps the update due")
  func networkLossFailingEveryServerKeepsUpdateDue() async {
    let suite = TestDefaults.makeSuite()
    let sleep = SleepSpy()
    let trigger = TriggerStub()
    let reachability = MockNetworkReachabilityMonitor()
    var reported = false
    let scheduler = makeScheduler(
      suite: suite,
      sleep: sleep,
      trigger: trigger,
      reachability: reachability,
      outcomes: { _ in reported = true }
    )
    let due = clock.now.addingTimeInterval(-1)
    Defaults[.gravityUpdateCadence(suite: suite)] = .daily
    Defaults[.gravityUpdateNextDue(suite: suite)] = due
    trigger.outcome = [
      UUID(): .failed(.network("lost")),
      UUID(): .failed(.network("lost"))
    ]
    scheduler.checkNow()
    await waitUntil { trigger.callCount == 1 }

    reachability.send(.lost)
    trigger.completeNext()
    await waitUntil { sleep.intervals == [60] }

    #expect(Defaults[.gravityUpdateNextDue(suite: suite)] == due)
    #expect(!reported)
  }

  @Test("a drop and return during a failed update checks again after 60 seconds")
  func dropAndReturnDuringFailedUpdateChecksAgainAfter60Seconds() async {
    let suite = TestDefaults.makeSuite()
    let sleep = SleepSpy()
    let trigger = TriggerStub()
    let reachability = MockNetworkReachabilityMonitor()
    let scheduler = makeScheduler(
      suite: suite,
      sleep: sleep,
      trigger: trigger,
      reachability: reachability
    )
    let due = clock.now.addingTimeInterval(-1)
    Defaults[.gravityUpdateCadence(suite: suite)] = .daily
    Defaults[.gravityUpdateNextDue(suite: suite)] = due
    trigger.outcome = [UUID(): .failed(.network("lost"))]
    scheduler.checkNow()
    await waitUntil { trigger.callCount == 1 }

    reachability.send(.lost)
    reachability.send(.available)
    trigger.completeNext()
    await waitUntil { sleep.intervals == [60] }

    #expect(Defaults[.gravityUpdateNextDue(suite: suite)] == due)
  }

  @Test("a network loss with one server updated advances nextDue")
  func networkLossWithOneServerUpdatedAdvancesNextDue() async {
    let suite = TestDefaults.makeSuite()
    let sleep = SleepSpy()
    let trigger = TriggerStub()
    let reachability = MockNetworkReachabilityMonitor()
    let outcomes: [UUID: GravityUpdateOutcome] = [
      UUID(): .succeeded,
      UUID(): .failed(.network("lost"))
    ]
    var reported: [UUID: GravityUpdateOutcome] = [:]
    let scheduler = makeScheduler(
      suite: suite,
      sleep: sleep,
      trigger: trigger,
      reachability: reachability,
      outcomes: { reported = $0 }
    )
    Defaults[.gravityUpdateCadence(suite: suite)] = .daily
    Defaults[.gravityUpdateNextDue(suite: suite)] = clock.now.addingTimeInterval(-1)
    trigger.outcome = outcomes
    scheduler.checkNow()
    await waitUntil { trigger.callCount == 1 }

    reachability.send(.lost)
    trigger.completeNext()
    await waitUntil { reported == outcomes }

    #expect(Defaults[.gravityUpdateNextDue(suite: suite)] == clock.now.addingTimeInterval(24 * 3600))
    #expect(reported == outcomes)
  }
}

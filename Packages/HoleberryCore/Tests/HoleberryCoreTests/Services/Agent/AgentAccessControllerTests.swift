import Defaults
import Foundation
import HoleberryCoreTestSupport
import Testing
import os

@testable import HoleberryCore

private final class EventLog: Sendable {
  private let entries = OSAllocatedUnfairLock<[String]>(initialState: [])

  func append(_ entry: String) {
    entries.withLock { $0.append(entry) }
  }

  var values: [String] {
    entries.withLock { $0 }
  }
}

@MainActor
private final class RecordingConfirming: AgentConfirming {
  let base = MockAgentConfirming()
  private let events: EventLog

  init(events: EventLog) {
    self.events = events
  }

  func confirm(_ confirmation: AgentConfirmation) async -> AgentConfirmationAnswer {
    await base.confirm(confirmation)
  }

  func declinePending() {
    events.append("declinePending")
    base.declinePending()
  }
}

private func drainMainQueue() async {
  await withCheckedContinuation { continuation in
    DispatchQueue.main.async {
      continuation.resume()
    }
  }
}

@MainActor
@Suite("AgentAccessController")
struct AgentAccessControllerTests {
  @Test("Access off at start creates no listener")
  func offAtStart() async {
    let suite = TestDefaults.makeSuite()
    let events = EventLog()
    let confirming = RecordingConfirming(events: events)
    let scheduler = MockPollScheduler()
    var makeListenerCallCount = 0
    var listeners: [MockAgentSocketListening] = []
    let controller = AgentAccessController(
      defaultsSuite: suite,
      confirming: confirming,
      scheduler: scheduler
    ) {
      makeListenerCallCount += 1
      let listener = MockAgentSocketListening()
      listeners.append(listener)
      return listener
    }
    defer { controller.stop() }

    controller.start()
    await drainMainQueue()

    #expect(makeListenerCallCount == 0)
    #expect(listeners.isEmpty)
    #expect(confirming.base.declinePendingCallCount == 0)
  }

  @Test("Access on at start starts one listener")
  func onAtStart() async {
    let suite = TestDefaults.makeSuite()
    Defaults[.agentAccessEnabled(suite: suite)] = true
    let events = EventLog()
    let confirming = RecordingConfirming(events: events)
    let scheduler = MockPollScheduler()
    var makeListenerCallCount = 0
    var listeners: [MockAgentSocketListening] = []
    let controller = AgentAccessController(
      defaultsSuite: suite,
      confirming: confirming,
      scheduler: scheduler
    ) {
      makeListenerCallCount += 1
      let listener = MockAgentSocketListening()
      listeners.append(listener)
      return listener
    }
    defer { controller.stop() }

    controller.start()
    await waitUntil { scheduler.isRunning }
    await scheduler.fireTick()
    await waitUntil { listeners.count == 1 && listeners[0].startCallCount == 1 }

    #expect(makeListenerCallCount == 1)
    #expect(listeners[0].startCallCount == 1)
    #expect(listeners[0].stopCallCount == 0)

    controller.start()
    await drainMainQueue()
    #expect(makeListenerCallCount == 1)
    #expect(listeners[0].startCallCount == 1)
  }

  @Test("Access turned on later starts one listener")
  func onLater() async {
    let suite = TestDefaults.makeSuite()
    let events = EventLog()
    let confirming = RecordingConfirming(events: events)
    let scheduler = MockPollScheduler()
    var makeListenerCallCount = 0
    var listeners: [MockAgentSocketListening] = []
    let controller = AgentAccessController(
      defaultsSuite: suite,
      confirming: confirming,
      scheduler: scheduler
    ) {
      makeListenerCallCount += 1
      let listener = MockAgentSocketListening()
      listeners.append(listener)
      return listener
    }
    defer { controller.stop() }

    controller.start()
    await drainMainQueue()
    #expect(makeListenerCallCount == 0)

    Defaults[.agentAccessEnabled(suite: suite)] = true
    await waitUntil { scheduler.isRunning }
    await scheduler.fireTick()
    await waitUntil { listeners.count == 1 && listeners[0].startCallCount == 1 }

    #expect(makeListenerCallCount == 1)
    #expect(listeners[0].startCallCount == 1)
  }

  @Test("Access turned off stops the listener then declines pending confirmation")
  func offStopsThenDeclines() async {
    let suite = TestDefaults.makeSuite()
    Defaults[.agentAccessEnabled(suite: suite)] = true
    let events = EventLog()
    let confirming = RecordingConfirming(events: events)
    let scheduler = MockPollScheduler()
    var listeners: [MockAgentSocketListening] = []
    let controller = AgentAccessController(
      defaultsSuite: suite,
      confirming: confirming,
      scheduler: scheduler
    ) {
      let listener = MockAgentSocketListening()
      listeners.append(listener)
      return listener
    }
    defer { controller.stop() }

    controller.start()
    await waitUntil { scheduler.isRunning }
    await scheduler.fireTick()
    await waitUntil { listeners.count == 1 && listeners[0].startCallCount == 1 }
    let listener = listeners[0]
    listener.stopHandler = { events.append("stop") }

    Defaults[.agentAccessEnabled(suite: suite)] = false
    await waitUntil { confirming.base.declinePendingCallCount == 1 }

    #expect(listener.stopCallCount == 1)
    #expect(events.values == ["stop", "declinePending"])
  }

  @Test("A failed start keeps no listener and the next turn-on creates another")
  func failedStart() async {
    let suite = TestDefaults.makeSuite()
    Defaults[.agentAccessEnabled(suite: suite)] = true
    let events = EventLog()
    let confirming = RecordingConfirming(events: events)
    let scheduler = MockPollScheduler()
    var makeListenerCallCount = 0
    var listeners: [MockAgentSocketListening] = []
    let controller = AgentAccessController(
      defaultsSuite: suite,
      confirming: confirming,
      scheduler: scheduler
    ) {
      makeListenerCallCount += 1
      let listener = MockAgentSocketListening()
      if makeListenerCallCount == 1 {
        listener.startError = .inUse
      }
      listeners.append(listener)
      return listener
    }
    defer { controller.stop() }

    controller.start()
    await waitUntil { scheduler.isRunning }
    await scheduler.fireTick()
    await waitUntil { listeners.count == 1 && listeners[0].startCallCount == 1 }

    #expect(Defaults[.agentAccessEnabled(suite: suite)])
    #expect(listeners[0].startCallCount == 1)
    #expect(listeners[0].stopCallCount == 0)
    #expect(confirming.base.declinePendingCallCount == 0)

    Defaults[.agentAccessEnabled(suite: suite)] = false
    await waitUntil { !scheduler.isRunning }
    #expect(listeners[0].stopCallCount == 0)
    #expect(confirming.base.declinePendingCallCount == 0)

    Defaults[.agentAccessEnabled(suite: suite)] = true
    await waitUntil { scheduler.startCount == 2 }
    await scheduler.fireTick()
    await waitUntil { listeners.count == 2 && listeners[1].startCallCount == 1 }

    #expect(makeListenerCallCount == 2)
    #expect(listeners[1].startCallCount == 1)
    #expect(listeners[0].stopCallCount == 0)
  }

  @Test("stop stops the listener and later key changes do nothing")
  func stopStopsAndLaterChangesDoNothing() async {
    let suite = TestDefaults.makeSuite()
    Defaults[.agentAccessEnabled(suite: suite)] = true
    let events = EventLog()
    let confirming = RecordingConfirming(events: events)
    let scheduler = MockPollScheduler()
    var makeListenerCallCount = 0
    var listeners: [MockAgentSocketListening] = []
    let controller = AgentAccessController(
      defaultsSuite: suite,
      confirming: confirming,
      scheduler: scheduler
    ) {
      makeListenerCallCount += 1
      let listener = MockAgentSocketListening()
      listeners.append(listener)
      return listener
    }

    controller.start()
    await waitUntil { scheduler.isRunning }
    await scheduler.fireTick()
    await waitUntil { listeners.count == 1 && listeners[0].startCallCount == 1 }
    let listener = listeners[0]
    listener.stopHandler = { events.append("stop") }

    controller.stop()

    #expect(listener.stopCallCount == 1)
    #expect(confirming.base.declinePendingCallCount == 1)
    #expect(events.values == ["stop", "declinePending"])

    controller.stop()
    #expect(listener.stopCallCount == 1)
    #expect(confirming.base.declinePendingCallCount == 1)

    Defaults[.agentAccessEnabled(suite: suite)] = false
    await drainMainQueue()
    Defaults[.agentAccessEnabled(suite: suite)] = true
    await drainMainQueue()

    #expect(makeListenerCallCount == 1)
    #expect(listener.startCallCount == 1)
    #expect(listener.stopCallCount == 1)
    #expect(confirming.base.declinePendingCallCount == 1)
  }

  @Test("Scheduler starts with a 10 second interval when access is on")
  func schedulerStartsWithTenSecondInterval() async {
    let suite = TestDefaults.makeSuite()
    Defaults[.agentAccessEnabled(suite: suite)] = true
    let events = EventLog()
    let confirming = RecordingConfirming(events: events)
    let scheduler = MockPollScheduler()
    var makeListenerCallCount = 0
    let controller = AgentAccessController(
      defaultsSuite: suite,
      confirming: confirming,
      scheduler: scheduler
    ) {
      makeListenerCallCount += 1
      return MockAgentSocketListening()
    }
    defer { controller.stop() }

    controller.start()
    await waitUntil { scheduler.isRunning }

    #expect(scheduler.startCount == 1)
    #expect(scheduler.lastInterval == 10)
    #expect(makeListenerCallCount == 0)

    await scheduler.fireTick()
    #expect(makeListenerCallCount == 1)
  }

  @Test("Scheduler does not start when access is off")
  func schedulerDoesNotStartWhenOff() async {
    let suite = TestDefaults.makeSuite()
    let events = EventLog()
    let confirming = RecordingConfirming(events: events)
    let scheduler = MockPollScheduler()
    var makeListenerCallCount = 0
    let controller = AgentAccessController(
      defaultsSuite: suite,
      confirming: confirming,
      scheduler: scheduler
    ) {
      makeListenerCallCount += 1
      return MockAgentSocketListening()
    }
    defer { controller.stop() }

    controller.start()
    await drainMainQueue()

    #expect(scheduler.startCount == 0)
    #expect(!scheduler.isRunning)
    #expect(makeListenerCallCount == 0)
  }

  @Test("A failed start is retried on the next tick with a new listener")
  func failedStartRetriesOnNextTick() async {
    let suite = TestDefaults.makeSuite()
    Defaults[.agentAccessEnabled(suite: suite)] = true
    let events = EventLog()
    let confirming = RecordingConfirming(events: events)
    let scheduler = MockPollScheduler()
    var makeListenerCallCount = 0
    var listeners: [MockAgentSocketListening] = []
    let controller = AgentAccessController(
      defaultsSuite: suite,
      confirming: confirming,
      scheduler: scheduler
    ) {
      makeListenerCallCount += 1
      let listener = MockAgentSocketListening()
      if makeListenerCallCount == 1 {
        listener.startError = .inUse
      }
      listeners.append(listener)
      return listener
    }
    defer { controller.stop() }

    controller.start()
    await waitUntil { scheduler.isRunning }
    await scheduler.fireTick()

    #expect(listeners.count == 1)
    #expect(listeners[0].startCallCount == 1)

    await scheduler.fireTick()

    #expect(makeListenerCallCount == 2)
    #expect(listeners.count == 2)
    #expect(listeners[1].startCallCount == 1)
    #expect(listeners[0].stopCallCount == 0)
    #expect(confirming.base.declinePendingCallCount == 0)
  }

  @Test("A healthy listener is left alone on later ticks")
  func healthyListenerLeftAlone() async {
    let suite = TestDefaults.makeSuite()
    Defaults[.agentAccessEnabled(suite: suite)] = true
    let events = EventLog()
    let confirming = RecordingConfirming(events: events)
    let scheduler = MockPollScheduler()
    var makeListenerCallCount = 0
    var listeners: [MockAgentSocketListening] = []
    let controller = AgentAccessController(
      defaultsSuite: suite,
      confirming: confirming,
      scheduler: scheduler
    ) {
      makeListenerCallCount += 1
      let listener = MockAgentSocketListening()
      listeners.append(listener)
      return listener
    }
    defer { controller.stop() }

    controller.start()
    await waitUntil { scheduler.isRunning }
    await scheduler.fireTick()
    await scheduler.fireTick()
    await scheduler.fireTick()

    #expect(makeListenerCallCount == 1)
    #expect(listeners.count == 1)
    #expect(listeners[0].startCallCount == 1)
    #expect(listeners[0].stopCallCount == 0)
    #expect(confirming.base.declinePendingCallCount == 0)
  }

  @Test("A lost socket file stops the listener, declines confirmations and starts a new one")
  func lostSocketFileRestartsOnSameTick() async {
    let suite = TestDefaults.makeSuite()
    Defaults[.agentAccessEnabled(suite: suite)] = true
    let events = EventLog()
    let confirming = RecordingConfirming(events: events)
    let scheduler = MockPollScheduler()
    var makeListenerCallCount = 0
    var listeners: [MockAgentSocketListening] = []
    let controller = AgentAccessController(
      defaultsSuite: suite,
      confirming: confirming,
      scheduler: scheduler
    ) {
      makeListenerCallCount += 1
      let listener = MockAgentSocketListening()
      listeners.append(listener)
      return listener
    }
    defer { controller.stop() }

    controller.start()
    await waitUntil { scheduler.isRunning }
    await scheduler.fireTick()
    let first = listeners[0]
    first.isAtPath = false
    first.stopHandler = { events.append("stop") }

    await scheduler.fireTick()

    #expect(first.stopCallCount == 1)
    #expect(confirming.base.declinePendingCallCount == 1)
    #expect(events.values == ["stop", "declinePending"])
    #expect(makeListenerCallCount == 2)
    #expect(listeners.count == 2)
    #expect(listeners[1].startCallCount == 1)
  }

  @Test("Turning access off stops the scheduler and a later tick makes no listener")
  func turnOffStopsScheduler() async {
    let suite = TestDefaults.makeSuite()
    Defaults[.agentAccessEnabled(suite: suite)] = true
    let events = EventLog()
    let confirming = RecordingConfirming(events: events)
    let scheduler = MockPollScheduler()
    var makeListenerCallCount = 0
    var listeners: [MockAgentSocketListening] = []
    let controller = AgentAccessController(
      defaultsSuite: suite,
      confirming: confirming,
      scheduler: scheduler
    ) {
      makeListenerCallCount += 1
      let listener = MockAgentSocketListening()
      listeners.append(listener)
      return listener
    }
    defer { controller.stop() }

    controller.start()
    await waitUntil { scheduler.isRunning }
    await scheduler.fireTick()

    Defaults[.agentAccessEnabled(suite: suite)] = false
    await waitUntil { !scheduler.isRunning }

    #expect(scheduler.stopCount == 1)
    #expect(listeners[0].stopCallCount == 1)
    #expect(confirming.base.declinePendingCallCount == 1)

    await scheduler.fireTick()

    #expect(makeListenerCallCount == 1)
    #expect(listeners.count == 1)
  }

  @Test("stop stops the scheduler and a later tick makes no listener")
  func stopStopsScheduler() async {
    let suite = TestDefaults.makeSuite()
    Defaults[.agentAccessEnabled(suite: suite)] = true
    let events = EventLog()
    let confirming = RecordingConfirming(events: events)
    let scheduler = MockPollScheduler()
    var makeListenerCallCount = 0
    var listeners: [MockAgentSocketListening] = []
    let controller = AgentAccessController(
      defaultsSuite: suite,
      confirming: confirming,
      scheduler: scheduler
    ) {
      makeListenerCallCount += 1
      let listener = MockAgentSocketListening()
      listeners.append(listener)
      return listener
    }

    controller.start()
    await waitUntil { scheduler.isRunning }
    await scheduler.fireTick()

    controller.stop()

    #expect(!scheduler.isRunning)
    #expect(scheduler.stopCount == 1)
    #expect(listeners[0].stopCallCount == 1)
    #expect(confirming.base.declinePendingCallCount == 1)

    await scheduler.fireTick()

    #expect(makeListenerCallCount == 1)
    #expect(listeners.count == 1)
  }
}

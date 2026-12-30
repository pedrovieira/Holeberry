import Foundation
import HoleberryCoreTestSupport
import Testing

@testable import HoleberryCore

private func drainMainQueue() async {
  await withCheckedContinuation { continuation in
    DispatchQueue.main.async {
      continuation.resume()
    }
  }
}

private func accessPermissions(_ isEnabled: Bool) -> AgentPermissions {
  var permissions = AgentPermissions.defaultValue
  permissions.isEnabled = isEnabled
  return permissions
}

@MainActor
@Suite("AgentAccessController")
struct AgentAccessControllerTests {
  @Test("Access off at start creates no listener")
  func offAtStart() async {
    let store = MockAgentPermissionsStore()
    let scheduler = MockPollScheduler()
    var makeListenerCallCount = 0
    var listeners: [MockAgentSocketListening] = []
    let controller = AgentAccessController(
      permissionsStore: store,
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
  }

  @Test("Access on at start starts one listener")
  func onAtStart() async {
    let store = MockAgentPermissionsStore(permissions: accessPermissions(true))
    let scheduler = MockPollScheduler()
    var makeListenerCallCount = 0
    var listeners: [MockAgentSocketListening] = []
    let controller = AgentAccessController(
      permissionsStore: store,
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
    let store = MockAgentPermissionsStore()
    let scheduler = MockPollScheduler()
    var makeListenerCallCount = 0
    var listeners: [MockAgentSocketListening] = []
    let controller = AgentAccessController(
      permissionsStore: store,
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

    store.permissions = accessPermissions(true)
    await waitUntil { scheduler.isRunning }
    await scheduler.fireTick()
    await waitUntil { listeners.count == 1 && listeners[0].startCallCount == 1 }

    #expect(makeListenerCallCount == 1)
    #expect(listeners[0].startCallCount == 1)
  }

  @Test("Access turned off stops the listener")
  func offStopsListener() async {
    let store = MockAgentPermissionsStore(permissions: accessPermissions(true))
    let scheduler = MockPollScheduler()
    var listeners: [MockAgentSocketListening] = []
    let controller = AgentAccessController(
      permissionsStore: store,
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

    store.permissions = accessPermissions(false)
    await waitUntil { listener.stopCallCount == 1 }

    #expect(listener.stopCallCount == 1)
  }

  @Test("A failed start keeps no listener and the next turn-on creates another")
  func failedStart() async {
    let store = MockAgentPermissionsStore(permissions: accessPermissions(true))
    let scheduler = MockPollScheduler()
    var makeListenerCallCount = 0
    var listeners: [MockAgentSocketListening] = []
    let controller = AgentAccessController(
      permissionsStore: store,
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

    #expect(store.permissions.isEnabled)
    #expect(listeners[0].startCallCount == 1)
    #expect(listeners[0].stopCallCount == 0)

    store.permissions = accessPermissions(false)
    await waitUntil { !scheduler.isRunning }
    #expect(listeners[0].stopCallCount == 0)

    store.permissions = accessPermissions(true)
    await waitUntil { scheduler.startCount == 2 }
    await scheduler.fireTick()
    await waitUntil { listeners.count == 2 && listeners[1].startCallCount == 1 }

    #expect(makeListenerCallCount == 2)
    #expect(listeners[1].startCallCount == 1)
    #expect(listeners[0].stopCallCount == 0)
  }

  @Test("stop stops the listener and later key changes do nothing")
  func stopStopsAndLaterChangesDoNothing() async {
    let store = MockAgentPermissionsStore(permissions: accessPermissions(true))
    let scheduler = MockPollScheduler()
    var makeListenerCallCount = 0
    var listeners: [MockAgentSocketListening] = []
    let controller = AgentAccessController(
      permissionsStore: store,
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

    controller.stop()

    #expect(listener.stopCallCount == 1)

    controller.stop()
    #expect(listener.stopCallCount == 1)

    store.permissions = accessPermissions(false)
    await drainMainQueue()
    store.permissions = accessPermissions(true)
    await drainMainQueue()

    #expect(makeListenerCallCount == 1)
    #expect(listener.startCallCount == 1)
    #expect(listener.stopCallCount == 1)
  }

  @Test("Scheduler starts with a 10 second interval when access is on")
  func schedulerStartsWithTenSecondInterval() async {
    let store = MockAgentPermissionsStore(permissions: accessPermissions(true))
    let scheduler = MockPollScheduler()
    var makeListenerCallCount = 0
    let controller = AgentAccessController(
      permissionsStore: store,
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
    let store = MockAgentPermissionsStore()
    let scheduler = MockPollScheduler()
    var makeListenerCallCount = 0
    let controller = AgentAccessController(
      permissionsStore: store,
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
    let store = MockAgentPermissionsStore(permissions: accessPermissions(true))
    let scheduler = MockPollScheduler()
    var makeListenerCallCount = 0
    var listeners: [MockAgentSocketListening] = []
    let controller = AgentAccessController(
      permissionsStore: store,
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
  }

  @Test("A healthy listener is left alone on later ticks")
  func healthyListenerLeftAlone() async {
    let store = MockAgentPermissionsStore(permissions: accessPermissions(true))
    let scheduler = MockPollScheduler()
    var makeListenerCallCount = 0
    var listeners: [MockAgentSocketListening] = []
    let controller = AgentAccessController(
      permissionsStore: store,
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
  }

  @Test("A lost socket file stops the listener and starts a new one")
  func lostSocketFileRestartsOnSameTick() async {
    let store = MockAgentPermissionsStore(permissions: accessPermissions(true))
    let scheduler = MockPollScheduler()
    var makeListenerCallCount = 0
    var listeners: [MockAgentSocketListening] = []
    let controller = AgentAccessController(
      permissionsStore: store,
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

    await scheduler.fireTick()

    #expect(first.stopCallCount == 1)
    #expect(makeListenerCallCount == 2)
    #expect(listeners.count == 2)
    #expect(listeners[1].startCallCount == 1)
  }

  @Test("Turning access off stops the scheduler and a later tick makes no listener")
  func turnOffStopsScheduler() async {
    let store = MockAgentPermissionsStore(permissions: accessPermissions(true))
    let scheduler = MockPollScheduler()
    var makeListenerCallCount = 0
    var listeners: [MockAgentSocketListening] = []
    let controller = AgentAccessController(
      permissionsStore: store,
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

    store.permissions = accessPermissions(false)
    await waitUntil { !scheduler.isRunning }

    #expect(scheduler.stopCount == 1)
    #expect(listeners[0].stopCallCount == 1)

    await scheduler.fireTick()

    #expect(makeListenerCallCount == 1)
    #expect(listeners.count == 1)
  }

  @Test("stop stops the scheduler and a later tick makes no listener")
  func stopStopsScheduler() async {
    let store = MockAgentPermissionsStore(permissions: accessPermissions(true))
    let scheduler = MockPollScheduler()
    var makeListenerCallCount = 0
    var listeners: [MockAgentSocketListening] = []
    let controller = AgentAccessController(
      permissionsStore: store,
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

    await scheduler.fireTick()

    #expect(makeListenerCallCount == 1)
    #expect(listeners.count == 1)
  }
}

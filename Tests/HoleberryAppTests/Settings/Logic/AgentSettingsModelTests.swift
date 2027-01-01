import Foundation
import HoleberryCore
import HoleberryCoreTestSupport
import Testing

@MainActor
@Suite("Agent settings model")
struct AgentSettingsModelTests {
  private static let saveAlert = AgentSettingsAlert(
    title: "This setting was not saved",
    message: "Holeberry could not write to the Keychain."
  )

  @Test("Setting one value saves only that change")
  func setSavesOneChange() {
    let initial = AgentPermissions(
      isEnabled: false,
      allowsBlockingChanges: true,
      allowsDomainUnblocks: false,
      allowsGravityUpdates: true
    )
    let store = MockAgentPermissionsStore(permissions: initial)
    let model = makeModel(store: store)

    model.set(\.isEnabled, to: true)

    let expected = AgentPermissions(
      isEnabled: true,
      allowsBlockingChanges: true,
      allowsDomainUnblocks: false,
      allowsGravityUpdates: true
    )
    #expect(store.saveCallCount == 1)
    #expect(store.lastSavedPermissions == expected)
    #expect(store.permissions == expected)
    #expect(model.permissions == expected)
    #expect(model.alert == nil)
  }

  @Test("Turning access off and on keeps the action values")
  func togglingAccessKeepsActionValues() {
    let store = MockAgentPermissionsStore()
    let model = makeModel(store: store)
    model.set(\.allowsBlockingChanges, to: true)
    model.set(\.allowsDomainUnblocks, to: true)
    model.set(\.allowsGravityUpdates, to: true)

    model.set(\.isEnabled, to: true)
    model.set(\.isEnabled, to: false)
    model.set(\.isEnabled, to: true)

    let expected = AgentPermissions(
      isEnabled: true,
      allowsBlockingChanges: true,
      allowsDomainUnblocks: true,
      allowsGravityUpdates: true
    )
    #expect(model.permissions == expected)
    #expect(store.permissions == expected)
  }

  @Test("A save failure restores the stored value and sets the alert")
  func saveFailureRestoresStoredValue() {
    let initial = AgentPermissions(
      isEnabled: true,
      allowsBlockingChanges: false,
      allowsDomainUnblocks: true,
      allowsGravityUpdates: false
    )
    let store = MockAgentPermissionsStore(permissions: initial)
    store.saveErrorStub = NSError(domain: "test", code: 1)
    let model = makeModel(store: store)

    model.set(\.isEnabled, to: false)

    #expect(store.saveCallCount == 1)
    #expect(store.permissions == initial)
    #expect(model.permissions == initial)
    #expect(model.alert == Self.saveAlert)
  }

  @Test("A nil store keeps defaults and sets the alert")
  func nilStoreKeepsDefaults() {
    let model = AgentSettingsModel(permissionsStore: nil, installers: [:])

    #expect(model.permissions == .defaultValue)

    model.set(\.isEnabled, to: true)
    model.set(\.allowsBlockingChanges, to: true)

    #expect(model.permissions == .defaultValue)
    #expect(model.alert == Self.saveAlert)
  }

  @Test("Perform action reads the disk state and refreshes after success")
  func performActionChoosesOperationFromDisk() async {
    let command = MockManagedLinkInstalling()
    command.stateStub = .notInstalled
    let skill = MockManagedLinkInstalling()
    skill.stateStub = .installed
    let model = makeModel(command: command, skill: skill)

    await model.performAction(for: .command)

    #expect(command.installCallCount == 1)
    #expect(command.removeCallCount == 0)
    #expect(command.stateCallCount == 2)
    #expect(model.installStates[.command] == .notInstalled)
    #expect(model.installStates[.skill] == .installed)

    await model.performAction(for: .skill)

    #expect(skill.installCallCount == 0)
    #expect(skill.removeCallCount == 1)
    #expect(skill.stateCallCount == 3)
    #expect(command.stateCallCount == 3)
    #expect(model.alert == nil)
  }

  @Test("Perform action does nothing for a conflict")
  func performActionSkipsConflict() async {
    let command = MockManagedLinkInstalling()
    command.stateStub = .conflict(path: "/x")
    let model = makeModel(command: command)

    await model.performAction(for: .command)

    #expect(command.installCallCount == 0)
    #expect(command.removeCallCount == 0)
    #expect(model.installStates[.command] == .conflict(path: "/x"))
    #expect(model.alert == nil)
    #expect(model.busyItems.isEmpty)
  }

  @Test("The item is busy only while the call runs and a second call does nothing")
  func busyWhileInFlight() async {
    let gate = CallGate()
    let command = MockManagedLinkInstalling()
    command.installHandler = {
      await gate.wait()
      return .success(())
    }
    let model = makeModel(command: command)

    let task = Task { await model.performAction(for: .command) }
    await waitUntil { gate.waitingCount == 1 }

    #expect(model.busyItems == [.command])
    await model.performAction(for: .command)
    #expect(command.installCallCount == 1)
    #expect(command.stateCallCount == 1)

    gate.releaseFirst()
    await task.value
    #expect(model.busyItems.isEmpty)
    #expect(command.stateCallCount == 2)
  }

  @Test("App not installed sets the install alert and re-reads state")
  func appNotInstalledAlert() async {
    let command = MockManagedLinkInstalling()
    command.installErrorStub = .appNotInstalled
    let model = makeModel(command: command)

    await model.performAction(for: .command)

    let expected = AgentSettingsAlert(
      title: "Could not install",
      message: "Move Holeberry to the Applications folder first."
    )
    #expect(model.alert == expected)
    #expect(command.stateCallCount == 2)
    #expect(model.busyItems.isEmpty)
  }

  @Test("Target missing sets the install alert and re-reads state")
  func targetMissingAlert() async {
    let command = MockManagedLinkInstalling()
    command.installErrorStub = .targetMissing
    let model = makeModel(command: command)

    await model.performAction(for: .command)

    let expected = AgentSettingsAlert(
      title: "Could not install",
      message: "This copy of Holeberry does not contain this item."
    )
    #expect(model.alert == expected)
    #expect(command.stateCallCount == 2)
    #expect(model.busyItems.isEmpty)
  }

  @Test("A failed install shows the error text and re-reads state")
  func failedInstallAlert() async {
    let command = MockManagedLinkInstalling()
    command.installErrorStub = .failed("Disk is full")
    let model = makeModel(command: command)

    await model.performAction(for: .command)

    let expected = AgentSettingsAlert(
      title: "Could not install",
      message: "Disk is full"
    )
    #expect(model.alert == expected)
    #expect(command.stateCallCount == 2)
    #expect(model.busyItems.isEmpty)
  }

  @Test("A failed remove shows the error text and re-reads state")
  func failedRemoveAlert() async {
    let command = MockManagedLinkInstalling()
    command.stateStub = .installed
    command.removeErrorStub = .failed("Disk is full")
    let model = makeModel(command: command)

    await model.performAction(for: .command)

    let expected = AgentSettingsAlert(
      title: "Could not remove",
      message: "Disk is full"
    )
    #expect(model.alert == expected)
    #expect(command.removeCallCount == 1)
    #expect(command.stateCallCount == 2)
    #expect(model.busyItems.isEmpty)
  }

  @Test("A cancelled action shows no alert and re-reads state")
  func cancelledActionHasNoAlert() async {
    let command = MockManagedLinkInstalling()
    command.installErrorStub = .cancelled
    let model = makeModel(command: command)

    await model.performAction(for: .command)

    #expect(model.alert == nil)
    #expect(command.stateCallCount == 2)
    #expect(model.busyItems.isEmpty)
  }

  @Test("A conflict error shows no alert and shows the new state")
  func conflictErrorHasNoAlert() async {
    let command = MockManagedLinkInstalling()
    let commandBox = MockBox(command)
    command.installHandler = {
      commandBox.value.stateStub = .conflict(path: "/x")
      return .failure(.conflict(path: "/x"))
    }
    let model = makeModel(command: command)

    await model.performAction(for: .command)

    #expect(model.alert == nil)
    #expect(command.stateCallCount == 2)
    #expect(model.installStates[.command] == .conflict(path: "/x"))
    #expect(model.busyItems.isEmpty)
  }

  @Test("Refreshing states does not change busy items")
  func refreshDoesNotChangeBusyItems() async {
    let gate = CallGate()
    let command = MockManagedLinkInstalling()
    command.installHandler = {
      await gate.wait()
      return .success(())
    }
    let model = makeModel(command: command)
    let task = Task { await model.performAction(for: .command) }
    await waitUntil { gate.waitingCount == 1 }

    model.refreshInstallStates()

    #expect(model.busyItems == [.command])
    gate.releaseFirst()
    await task.value
  }

  private func makeModel(
    store: MockAgentPermissionsStore? = MockAgentPermissionsStore(),
    command: MockManagedLinkInstalling = MockManagedLinkInstalling(),
    skill: MockManagedLinkInstalling = MockManagedLinkInstalling()
  ) -> AgentSettingsModel {
    AgentSettingsModel(
      permissionsStore: store,
      installers: [.command: command, .skill: skill]
    )
  }
}

private final class MockBox<Value>: @unchecked Sendable {
  let value: Value

  init(_ value: Value) {
    self.value = value
  }
}

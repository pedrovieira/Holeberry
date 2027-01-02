import Combine
import Foundation
import HoleberryCore

enum AgentInstallItem: CaseIterable {
  case command
  case skill
}

struct AgentSettingsAlert: Equatable {
  let title: String
  let message: String
}

@MainActor
final class AgentSettingsModel: ObservableObject {
  @Published private(set) var permissions: AgentPermissions
  @Published private(set) var installStates: [AgentInstallItem: ManagedLinkState]
  @Published private(set) var busyItems: Set<AgentInstallItem> = []
  @Published var alert: AgentSettingsAlert?

  private static let saveAlert = AgentSettingsAlert(
    title: String(localized: "This setting was not saved"),
    message: String(localized: "Holeberry could not write to the Keychain.")
  )

  private let permissionsStore: (any AgentPermissionsStoring)?
  private let installers: [AgentInstallItem: any ManagedLinkInstalling]

  init(
    permissionsStore: (any AgentPermissionsStoring)?,
    installers: [AgentInstallItem: any ManagedLinkInstalling]
  ) {
    self.permissionsStore = permissionsStore
    self.installers = installers
    self.permissions = permissionsStore?.permissions ?? .defaultValue
    var initialStates: [AgentInstallItem: ManagedLinkState] = [:]
    for item in AgentInstallItem.allCases {
      initialStates[item] = .notInstalled
    }
    self.installStates = initialStates
  }

  func set<Value>(_ keyPath: WritableKeyPath<AgentPermissions, Value>, to value: Value) {
    guard let permissionsStore else {
      objectWillChange.send()
      permissions = .defaultValue
      alert = Self.saveAlert
      return
    }
    var updated = permissionsStore.permissions
    updated[keyPath: keyPath] = value
    do {
      try permissionsStore.save(updated)
    } catch {
      alert = Self.saveAlert
    }
    objectWillChange.send()
    permissions = permissionsStore.permissions
  }

  func refreshInstallStates() {
    var states: [AgentInstallItem: ManagedLinkState] = [:]
    for item in AgentInstallItem.allCases {
      states[item] = installers[item]?.state() ?? .notInstalled
    }
    installStates = states
  }

  /// Removes when the item is installed, installs when it is not, and does nothing for a conflict.
  func performAction(for item: AgentInstallItem) async {
    guard !busyItems.contains(item), let installer = installers[item] else { return }
    let state = installer.state()
    if case .conflict = state {
      refreshInstallStates()
      return
    }
    busyItems.insert(item)
    defer { busyItems.remove(item) }
    do {
      try await runAction(installer, state: state)
    } catch {
      setAlert(for: error, isInstall: state == .notInstalled)
    }
    refreshInstallStates()
  }

  private func runAction(
    _ installer: any ManagedLinkInstalling,
    state: ManagedLinkState
  ) async throws(ManagedLinkError) {
    if state == .installed {
      try await installer.remove()
    } else {
      try await installer.install()
    }
  }

  private func setAlert(for error: ManagedLinkError, isInstall: Bool) {
    switch error {
    case .appNotInstalled:
      alert = AgentSettingsAlert(
        title: String(localized: "Could not install"),
        message: String(localized: "Move Holeberry to the Applications folder first.")
      )
    case .targetMissing:
      alert = AgentSettingsAlert(
        title: String(localized: "Could not install"),
        message: String(localized: "This copy of Holeberry does not contain this item.")
      )
    case .failed(let text):
      let title =
        isInstall
        ? String(localized: "Could not install")
        : String(localized: "Could not remove")
      alert = AgentSettingsAlert(title: title, message: text)
    case .cancelled, .conflict:
      break
    }
  }
}

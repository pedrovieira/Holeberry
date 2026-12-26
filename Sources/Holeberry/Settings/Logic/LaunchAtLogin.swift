import ServiceManagement

// MARK: - LoginItemStatus

/// Login-item registration status reported by a login item service.
enum LoginItemStatus: Sendable, Equatable {
  case notRegistered
  case enabled
  case requiresApproval
  case notFound
}

// MARK: - LoginItemServicing

/// Reports and changes the app's login-item registration.
protocol LoginItemServicing {
  var status: LoginItemStatus { get }
  func register() throws
  func unregister() throws
  func openLoginItemsSettings()
}

// MARK: - LiveLoginItemService

/// Live login-item service backed by `SMAppService.mainApp`.
struct LiveLoginItemService: LoginItemServicing {
  var status: LoginItemStatus {
    Self.loginItemStatus(SMAppService.mainApp.status)
  }

  func register() throws {
    try SMAppService.mainApp.register()
  }

  func unregister() throws {
    try SMAppService.mainApp.unregister()
  }

  func openLoginItemsSettings() {
    SMAppService.openSystemSettingsLoginItems()
  }

  static func loginItemStatus(_ status: SMAppService.Status) -> LoginItemStatus {
    switch status {
    case .notRegistered:
      return .notRegistered
    case .enabled:
      return .enabled
    case .requiresApproval:
      return .requiresApproval
    case .notFound:
      return .notFound
    @unknown default:
      return .notRegistered
    }
  }
}

// MARK: - LaunchAtLoginToggleResult

/// Result of a toggle attempt, including any error to log.
struct LaunchAtLoginToggleResult {
  let isOn: Bool
  let error: (any Error)?
}

// MARK: - LaunchAtLoginRules

/// Rules for reading and toggling the launch-at-login setting.
enum LaunchAtLoginRules {
  static func isOn(for status: LoginItemStatus) -> Bool {
    status == .enabled
  }

  static func toggle(on isOn: Bool, service: any LoginItemServicing) -> LaunchAtLoginToggleResult {
    var toggleError: (any Error)?
    do {
      if isOn {
        try service.register()
      } else {
        try service.unregister()
      }
    } catch {
      toggleError = error
    }
    let status = service.status
    if isOn && status == .requiresApproval {
      service.openLoginItemsSettings()
    }
    return LaunchAtLoginToggleResult(isOn: Self.isOn(for: status), error: toggleError)
  }
}

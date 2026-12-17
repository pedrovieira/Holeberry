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
}

// MARK: - SMAppServiceLoginItemService

/// Live login-item service backed by `SMAppService.mainApp`.
struct SMAppServiceLoginItemService: LoginItemServicing {
  var status: LoginItemStatus {
    Self.loginItemStatus(SMAppService.mainApp.status)
  }

  func register() throws {
    try SMAppService.mainApp.register()
  }

  func unregister() throws {
    try SMAppService.mainApp.unregister()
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

// MARK: - LaunchAtLoginState

/// Launch-at-login toggle and approval state.
struct LaunchAtLoginState: Equatable, Sendable {
  let isOn: Bool
  let requiresApproval: Bool
}

// MARK: - LaunchAtLoginToggleResult

/// Result of a toggle attempt, including any error to log.
struct LaunchAtLoginToggleResult {
  let state: LaunchAtLoginState
  let error: (any Error)?
}

// MARK: - LaunchAtLoginRules

/// Rules for syncing and toggling the launch-at-login setting.
enum LaunchAtLoginRules {
  static func sync(status: LoginItemStatus) -> LaunchAtLoginState {
    LaunchAtLoginState(
      isOn: status == .enabled,
      requiresApproval: status == .requiresApproval
    )
  }

  static func toggle(on isOn: Bool, service: any LoginItemServicing) -> LaunchAtLoginToggleResult {
    do {
      if isOn {
        try service.register()
      } else {
        try service.unregister()
      }
      let status = service.status
      let state = LaunchAtLoginState(
        isOn: isOn,
        requiresApproval: status == .requiresApproval
      )
      return LaunchAtLoginToggleResult(state: state, error: nil)
    } catch {
      let status = service.status
      let state = LaunchAtLoginState(
        isOn: !isOn,
        requiresApproval: status == .requiresApproval
      )
      return LaunchAtLoginToggleResult(state: state, error: error)
    }
  }
}

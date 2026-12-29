import Defaults
import Foundation

/// How much the `holeberry` command may do when agent access is on.
public enum AgentAccessLevel: String, Codable, Defaults.Serializable, CaseIterable, Sendable {
  case readOnly
  case readAndControl
}

/// The saved access settings for the `holeberry` command.
public struct AgentPermissions: Equatable, Sendable {
  public var isEnabled: Bool
  public var level: AgentAccessLevel
  public var allowsBlockingChanges: Bool
  public var allowsDomainUnblocks: Bool
  public var allowsGravityUpdates: Bool

  public init(
    isEnabled: Bool,
    level: AgentAccessLevel,
    allowsBlockingChanges: Bool,
    allowsDomainUnblocks: Bool,
    allowsGravityUpdates: Bool
  ) {
    self.isEnabled = isEnabled
    self.level = level
    self.allowsBlockingChanges = allowsBlockingChanges
    self.allowsDomainUnblocks = allowsDomainUnblocks
    self.allowsGravityUpdates = allowsGravityUpdates
  }

  public static func current(suite: UserDefaults = .standard) -> AgentPermissions {
    AgentPermissions(
      isEnabled: Defaults[.agentAccessEnabled(suite: suite)],
      level: Defaults[.agentAccessLevel(suite: suite)],
      allowsBlockingChanges: Defaults[.agentAllowsBlockingChanges(suite: suite)],
      allowsDomainUnblocks: Defaults[.agentAllowsDomainUnblocks(suite: suite)],
      allowsGravityUpdates: Defaults[.agentAllowsGravityUpdates(suite: suite)]
    )
  }

  func denial(for command: AgentCommand) -> AgentError? {
    guard isEnabled else {
      return AgentError(code: .accessOff, message: AgentReplyText.accessOff)
    }
    switch command {
    case .servers, .status, .stats, .blocked, .clients:
      return nil
    case .pause, .resume:
      guard level == .readAndControl, allowsBlockingChanges else {
        return actionNotAllowed()
      }
      return nil
    case .unblock:
      guard level == .readAndControl, allowsDomainUnblocks else {
        return actionNotAllowed()
      }
      return nil
    case .updateGravity:
      guard level == .readAndControl, allowsGravityUpdates else {
        return actionNotAllowed()
      }
      return nil
    }
  }

  private func actionNotAllowed() -> AgentError {
    AgentError(code: .actionNotAllowed, message: AgentReplyText.actionNotAllowed)
  }
}

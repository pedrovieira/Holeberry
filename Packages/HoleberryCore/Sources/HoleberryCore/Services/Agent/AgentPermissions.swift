import Foundation

/// How much the `holeberry` command may do when agent access is on.
public enum AgentAccessLevel: String, Codable, CaseIterable, Sendable {
  case readOnly
  case readAndControl
}

/// The saved access settings for the `holeberry` command.
public struct AgentPermissions: Codable, Equatable, Sendable {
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

  public static let defaultValue = AgentPermissions(
    isEnabled: false,
    level: .readOnly,
    allowsBlockingChanges: true,
    allowsDomainUnblocks: true,
    allowsGravityUpdates: true
  )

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

import Foundation

/// The saved access settings for the `holeberry` command.
public struct AgentPermissions: Codable, Equatable, Sendable {
  public var isEnabled: Bool
  public var allowsBlockingChanges: Bool
  public var allowsDomainUnblocks: Bool
  public var allowsGravityUpdates: Bool

  public init(
    isEnabled: Bool,
    allowsBlockingChanges: Bool,
    allowsDomainUnblocks: Bool,
    allowsGravityUpdates: Bool
  ) {
    self.isEnabled = isEnabled
    self.allowsBlockingChanges = allowsBlockingChanges
    self.allowsDomainUnblocks = allowsDomainUnblocks
    self.allowsGravityUpdates = allowsGravityUpdates
  }

  public static let defaultValue = AgentPermissions(
    isEnabled: false,
    allowsBlockingChanges: false,
    allowsDomainUnblocks: false,
    allowsGravityUpdates: false
  )

  func denial(for command: AgentCommand) -> AgentError? {
    guard isEnabled else {
      return AgentError(code: .accessOff, message: AgentReplyText.accessOff)
    }
    switch command {
    case .servers, .status, .stats, .blocked, .clients:
      return nil
    case .pause, .resume:
      guard allowsBlockingChanges else {
        return actionNotAllowed()
      }
      return nil
    case .unblock:
      guard allowsDomainUnblocks else {
        return actionNotAllowed()
      }
      return nil
    case .updateGravity:
      guard allowsGravityUpdates else {
        return actionNotAllowed()
      }
      return nil
    }
  }

  private func actionNotAllowed() -> AgentError {
    AgentError(code: .actionNotAllowed, message: AgentReplyText.actionNotAllowed)
  }
}

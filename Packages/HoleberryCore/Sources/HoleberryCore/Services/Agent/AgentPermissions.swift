import Foundation

public enum AgentAccessLevel: String, Codable, CaseIterable, Sendable {
  case readOnly
  case readAndWrite
}

/// The saved access settings for the `holeberry` command.
public struct AgentPermissions: Codable, Equatable, Sendable {
  public var isEnabled: Bool
  public var level: AgentAccessLevel

  public init(isEnabled: Bool, level: AgentAccessLevel) {
    self.isEnabled = isEnabled
    self.level = level
  }

  public static let defaultValue = AgentPermissions(
    isEnabled: false,
    level: .readOnly
  )

  func denial(for command: AgentCommand) -> AgentError? {
    guard isEnabled else {
      return AgentError(code: .accessOff, message: AgentReplyText.accessOff)
    }
    switch command {
    case .servers, .status, .stats, .blocked, .clients:
      return nil
    case .pause, .resume, .unblock, .updateGravity:
      guard level == .readAndWrite else {
        return actionNotAllowed()
      }
      return nil
    }
  }

  private func actionNotAllowed() -> AgentError {
    AgentError(code: .actionNotAllowed, message: AgentReplyText.actionNotAllowed)
  }
}

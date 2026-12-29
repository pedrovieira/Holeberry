import Foundation

/// Always declines agent confirmations until the app has a confirmation UI.
@MainActor
public final class DecliningAgentConfirmation: AgentConfirming {
  public init() {}

  public func confirm(_ confirmation: AgentConfirmation) async -> AgentConfirmationAnswer {
    .declined
  }

  public func declinePending() {}
}

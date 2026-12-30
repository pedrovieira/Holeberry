import Foundation

/// An action with no end time. Holeberry asks the user before it runs one.
/// All other actions need only the agent permissions. The value tells the prompt what to ask.
public enum AgentConfirmation: Equatable, Sendable {
  case pauseWithNoEnd
  case unblockPermanently(domain: String)
}

/// The user's answer to a confirmation request.
public enum AgentConfirmationAnswer: Equatable, Sendable {
  case allowed
  case declined
  case busy
}

/// Asks the user to allow an action of the `holeberry` command.
@MainActor
public protocol AgentConfirming: AnyObject {
  func confirm(_ confirmation: AgentConfirmation) async -> AgentConfirmationAnswer
  func declinePending()
}

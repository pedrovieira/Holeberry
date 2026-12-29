import Foundation

/// An action that needs the user's confirmation before it runs.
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

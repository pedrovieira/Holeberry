import Foundation
import HoleberryCore

/// Configurable mock implementing `AgentConfirming` with stub injection and
/// call tracking.
@MainActor
public final class MockAgentConfirming: AgentConfirming {
  public var confirmStub: AgentConfirmationAnswer = .declined
  public var confirmHandler: ((AgentConfirmation) async -> AgentConfirmationAnswer)?
  public private(set) var confirmCallCount = 0
  public private(set) var confirmCalls: [AgentConfirmation] = []
  public private(set) var confirmLastArgs: AgentConfirmation?
  public private(set) var declinePendingCallCount = 0

  public init() {}

  public func confirm(_ confirmation: AgentConfirmation) async -> AgentConfirmationAnswer {
    confirmCallCount += 1
    confirmCalls.append(confirmation)
    confirmLastArgs = confirmation
    if let confirmHandler {
      return await confirmHandler(confirmation)
    }
    return confirmStub
  }

  public func declinePending() {
    declinePendingCallCount += 1
  }
}

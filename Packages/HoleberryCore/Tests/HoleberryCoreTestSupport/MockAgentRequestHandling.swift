import Foundation
import HoleberryCore

/// Configurable mock implementing `AgentRequestHandling` with stub injection
/// and call tracking.
@MainActor
public final class MockAgentRequestHandling: AgentRequestHandling {
  public var handleStub: AgentReply = .success(.servers([]), problems: [])
  public var handleHandler: ((AgentRequest) async -> AgentReply)?
  public private(set) var handleCallCount = 0
  public private(set) var handleCalls: [AgentRequest] = []
  public private(set) var handleLastArgs: AgentRequest?

  public init() {}

  public func handle(_ request: AgentRequest) async -> AgentReply {
    handleCallCount += 1
    handleCalls.append(request)
    handleLastArgs = request
    if let handleHandler {
      return await handleHandler(request)
    }
    return handleStub
  }
}

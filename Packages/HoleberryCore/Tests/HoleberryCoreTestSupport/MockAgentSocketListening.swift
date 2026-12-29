import Foundation
import HoleberryCore
import os

/// Configurable mock implementing `AgentSocketListening` with stub injection
/// and call tracking.
public final class MockAgentSocketListening: AgentSocketListening {
  private struct State: Sendable {
    var isAtPath = true
    var startError: AgentSocketError?
    var startHandler: (@Sendable () -> Void)?
    var stopHandler: (@Sendable () -> Void)?
    var startCallCount = 0
    var stopCallCount = 0
  }

  private let state = OSAllocatedUnfairLock(initialState: State())

  public init() {}

  public var isAtPath: Bool {
    get { state.withLock { $0.isAtPath } }
    set { state.withLock { $0.isAtPath = newValue } }
  }

  public var startError: AgentSocketError? {
    get { state.withLock { $0.startError } }
    set { state.withLock { $0.startError = newValue } }
  }

  public var startHandler: (@Sendable () -> Void)? {
    get { state.withLock { $0.startHandler } }
    set { state.withLock { $0.startHandler = newValue } }
  }

  public var stopHandler: (@Sendable () -> Void)? {
    get { state.withLock { $0.stopHandler } }
    set { state.withLock { $0.stopHandler = newValue } }
  }

  public var startCallCount: Int {
    state.withLock { $0.startCallCount }
  }

  public var stopCallCount: Int {
    state.withLock { $0.stopCallCount }
  }

  public func start() throws(AgentSocketError) {
    let snapshot = state.withLock { state in
      state.startCallCount += 1
      return (handler: state.startHandler, error: state.startError)
    }
    snapshot.handler?()
    if let error = snapshot.error {
      throw error
    }
  }

  public func stop() {
    let handler = state.withLock { state -> (@Sendable () -> Void)? in
      state.stopCallCount += 1
      return state.stopHandler
    }
    handler?()
  }
}

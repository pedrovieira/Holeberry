import Foundation
import HoleberryCore
import os

/// Configurable mock implementing `PeerVerifying` with stub injection and
/// call tracking.
public final class MockPeerVerifying: PeerVerifying {
  private struct State: Sendable {
    var stub = true
    var handler: (@Sendable (Int32) -> Bool)?
    var callCount = 0
    var lastSocket: Int32?
  }

  private let state = OSAllocatedUnfairLock(initialState: State())

  public init() {}

  public var acceptsStub: Bool {
    get { state.withLock { $0.stub } }
    set { state.withLock { $0.stub = newValue } }
  }

  public var acceptsHandler: (@Sendable (Int32) -> Bool)? {
    get { state.withLock { $0.handler } }
    set { state.withLock { $0.handler = newValue } }
  }

  public var acceptsCallCount: Int {
    state.withLock { $0.callCount }
  }

  public var acceptsLastSocket: Int32? {
    state.withLock { $0.lastSocket }
  }

  public func accepts(socket: Int32) -> Bool {
    let snapshot = state.withLock { state in
      state.callCount += 1
      state.lastSocket = socket
      return (handler: state.handler, stub: state.stub)
    }
    if let handler = snapshot.handler {
      return handler(socket)
    }
    return snapshot.stub
  }
}

import Foundation
import HoleberryCore
import os

/// Configurable mock implementing `ManagedLinkInstalling` with stub injection
/// and call tracking.
public final class MockManagedLinkInstalling: ManagedLinkInstalling {
  private struct State: Sendable {
    var stateStub: ManagedLinkState = .notInstalled
    var installErrorStub: ManagedLinkError?
    var removeErrorStub: ManagedLinkError?
    var installHandler: (@Sendable () async -> Result<Void, ManagedLinkError>)?
    var removeHandler: (@Sendable () async -> Result<Void, ManagedLinkError>)?
    var stateCallCount = 0
    var installCallCount = 0
    var removeCallCount = 0
  }

  private let storage = OSAllocatedUnfairLock(initialState: State())

  public init() {}

  public var stateStub: ManagedLinkState {
    get { storage.withLock { $0.stateStub } }
    set { storage.withLock { $0.stateStub = newValue } }
  }

  public var installErrorStub: ManagedLinkError? {
    get { storage.withLock { $0.installErrorStub } }
    set { storage.withLock { $0.installErrorStub = newValue } }
  }

  public var removeErrorStub: ManagedLinkError? {
    get { storage.withLock { $0.removeErrorStub } }
    set { storage.withLock { $0.removeErrorStub = newValue } }
  }

  public var installHandler: (@Sendable () async -> Result<Void, ManagedLinkError>)? {
    get { storage.withLock { $0.installHandler } }
    set { storage.withLock { $0.installHandler = newValue } }
  }

  public var removeHandler: (@Sendable () async -> Result<Void, ManagedLinkError>)? {
    get { storage.withLock { $0.removeHandler } }
    set { storage.withLock { $0.removeHandler = newValue } }
  }

  public var stateCallCount: Int {
    storage.withLock { $0.stateCallCount }
  }

  public var installCallCount: Int {
    storage.withLock { $0.installCallCount }
  }

  public var removeCallCount: Int {
    storage.withLock { $0.removeCallCount }
  }

  public func state() -> ManagedLinkState {
    storage.withLock { state in
      state.stateCallCount += 1
      return state.stateStub
    }
  }

  public func install() async throws(ManagedLinkError) {
    let snapshot = storage.withLock { state in
      state.installCallCount += 1
      return (state.installHandler, state.installErrorStub)
    }
    if let handler = snapshot.0 {
      switch await handler() {
      case .success:
        return
      case .failure(let error):
        throw error
      }
    }
    if let error = snapshot.1 {
      throw error
    }
  }

  public func remove() async throws(ManagedLinkError) {
    let snapshot = storage.withLock { state in
      state.removeCallCount += 1
      return (state.removeHandler, state.removeErrorStub)
    }
    if let handler = snapshot.0 {
      switch await handler() {
      case .success:
        return
      case .failure(let error):
        throw error
      }
    }
    if let error = snapshot.1 {
      throw error
    }
  }
}

import Foundation
import HoleberryCore
import os

/// Configurable mock implementing `PrivilegedLinking` with stub injection and
/// call tracking.
public final class MockPrivilegedLinking: PrivilegedLinking {
  private struct State: Sendable {
    var createLinkErrorStub: ManagedLinkError?
    var removeLinkErrorStub: ManagedLinkError?
    var createLinkHandler: (@Sendable (ManagedLink) async -> Result<Void, ManagedLinkError>)?
    var removeLinkHandler: (@Sendable (ManagedLink) async -> Result<Void, ManagedLinkError>)?
    var createLinkCallCount = 0
    var removeLinkCallCount = 0
    var createLinkLastArgs: ManagedLink?
    var removeLinkLastArgs: ManagedLink?
  }

  private let storage = OSAllocatedUnfairLock(initialState: State())

  public init() {}

  public var createLinkErrorStub: ManagedLinkError? {
    get { storage.withLock { $0.createLinkErrorStub } }
    set { storage.withLock { $0.createLinkErrorStub = newValue } }
  }

  public var removeLinkErrorStub: ManagedLinkError? {
    get { storage.withLock { $0.removeLinkErrorStub } }
    set { storage.withLock { $0.removeLinkErrorStub = newValue } }
  }

  public var createLinkHandler: (@Sendable (ManagedLink) async -> Result<Void, ManagedLinkError>)? {
    get { storage.withLock { $0.createLinkHandler } }
    set { storage.withLock { $0.createLinkHandler = newValue } }
  }

  public var removeLinkHandler: (@Sendable (ManagedLink) async -> Result<Void, ManagedLinkError>)? {
    get { storage.withLock { $0.removeLinkHandler } }
    set { storage.withLock { $0.removeLinkHandler = newValue } }
  }

  public var createLinkCallCount: Int {
    storage.withLock { $0.createLinkCallCount }
  }

  public var removeLinkCallCount: Int {
    storage.withLock { $0.removeLinkCallCount }
  }

  public var createLinkLastArgs: ManagedLink? {
    storage.withLock { $0.createLinkLastArgs }
  }

  public var removeLinkLastArgs: ManagedLink? {
    storage.withLock { $0.removeLinkLastArgs }
  }

  public func createLink(_ link: ManagedLink) async throws(ManagedLinkError) {
    let snapshot = storage.withLock { state in
      state.createLinkCallCount += 1
      state.createLinkLastArgs = link
      return (state.createLinkHandler, state.createLinkErrorStub)
    }
    if let handler = snapshot.0 {
      switch await handler(link) {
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

  public func removeLink(_ link: ManagedLink) async throws(ManagedLinkError) {
    let snapshot = storage.withLock { state in
      state.removeLinkCallCount += 1
      state.removeLinkLastArgs = link
      return (state.removeLinkHandler, state.removeLinkErrorStub)
    }
    if let handler = snapshot.0 {
      switch await handler(link) {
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

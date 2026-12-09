import Foundation
import HoleberryCore

/// One `tryUnblock` call captured by `MockBrowserDomainUnblocking`.
public struct BrowserUnblockCall: Equatable, Sendable {
  public let domain: String
  public let duration: TimeInterval?

  public init(domain: String, duration: TimeInterval?) {
    self.domain = domain
    self.duration = duration
  }
}

/// Configurable mock implementing `BrowserDomainUnblocking` with stub injection
/// and call tracking.
@MainActor
public final class MockBrowserDomainUnblocking: BrowserDomainUnblocking {
  public var tryUnblockStub = BrowserDomainUnblockResult(outcome: .processed, requestedDomain: "")
  public var tryUnblockHandler:
    ((String, TimeInterval?, @MainActor ([String]) async -> Bool) async -> BrowserDomainUnblockResult)?
  public private(set) var tryUnblockCallCount = 0
  public private(set) var tryUnblockLastArgs: BrowserUnblockCall?

  public init() {}

  public func tryUnblock(
    domain: String,
    duration: TimeInterval?,
    unblockConfirmation: @MainActor ([String]) async -> Bool
  ) async -> BrowserDomainUnblockResult {
    tryUnblockCallCount += 1
    tryUnblockLastArgs = BrowserUnblockCall(domain: domain, duration: duration)
    if let tryUnblockHandler {
      return await tryUnblockHandler(domain, duration, unblockConfirmation)
    }
    return tryUnblockStub
  }
}

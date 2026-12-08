import Foundation
import HoleberryCore

/// One `unblock` call captured by `MockBrowserDomainUnblocking`.
public struct BrowserUnblockCall: Equatable, Sendable {
  public let domain: String
  public let duration: TimeInterval?

  public init(domain: String, duration: TimeInterval?) {
    self.domain = domain
    self.duration = duration
  }
}

/// One `unblockAnyway` call captured by `MockBrowserDomainUnblocking`.
public struct BrowserUnblockAnywayCall: Equatable, Sendable {
  public let hostnames: [String]
  public let requestedDomain: String
  public let duration: TimeInterval?

  public init(hostnames: [String], requestedDomain: String, duration: TimeInterval?) {
    self.hostnames = hostnames
    self.requestedDomain = requestedDomain
    self.duration = duration
  }
}

/// Configurable mock implementing `BrowserDomainUnblocking` with stub injection
/// and call tracking.
@MainActor
public final class MockBrowserDomainUnblocking: BrowserDomainUnblocking {
  public var unblockStub = BrowserDomainUnblockResult(outcome: .processed, requestedDomain: "")
  public var unblockHandler: ((String, TimeInterval?) async -> BrowserDomainUnblockResult)?
  public private(set) var unblockCallCount = 0
  public private(set) var unblockLastArgs: BrowserUnblockCall?

  public var unblockAnywayStub = BrowserDomainUnblockResult(outcome: .processed, requestedDomain: "")
  public var unblockAnywayHandler: (([String], String, TimeInterval?) async -> BrowserDomainUnblockResult)?
  public private(set) var unblockAnywayCallCount = 0
  public private(set) var unblockAnywayLastArgs: BrowserUnblockAnywayCall?

  public init() {}

  public func unblock(domain: String, duration: TimeInterval?) async -> BrowserDomainUnblockResult {
    unblockCallCount += 1
    unblockLastArgs = BrowserUnblockCall(domain: domain, duration: duration)
    if let unblockHandler { return await unblockHandler(domain, duration) }
    return unblockStub
  }

  public func unblockAnyway(
    hostnames: [String], requestedDomain: String, duration: TimeInterval?
  ) async -> BrowserDomainUnblockResult {
    unblockAnywayCallCount += 1
    unblockAnywayLastArgs = BrowserUnblockAnywayCall(
      hostnames: hostnames, requestedDomain: requestedDomain, duration: duration)
    if let unblockAnywayHandler {
      return await unblockAnywayHandler(hostnames, requestedDomain, duration)
    }
    return unblockAnywayStub
  }
}

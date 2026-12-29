import Foundation
import HoleberryCore

/// One `unblock` call captured by `MockDomainUnblocking`.
public struct UnblockCall: Equatable, Sendable {
  public let domain: String
  public let duration: TimeInterval?
  public let scope: ServerScope

  public init(domain: String, duration: TimeInterval?, scope: ServerScope) {
    self.domain = domain
    self.duration = duration
    self.scope = scope
  }
}

/// Configurable mock implementing `DomainUnblocking` with stub injection and
/// call tracking.
@MainActor
public final class MockDomainUnblocking: DomainUnblocking {
  public var unblockStub: [UUID: Result<DomainUnblockOutcome, ServerError>] = [:]
  public var unblockHandler: ((String, TimeInterval?) async -> [UUID: Result<DomainUnblockOutcome, ServerError>])?
  public private(set) var unblockCallCount = 0
  public private(set) var unblockCalls: [UnblockCall] = []
  public private(set) var unblockLastArgs: (domain: String, duration: TimeInterval?)?
  public var ownedHostnames: Set<String> = []
  public private(set) var ownsTemporaryUnblockCallCount = 0

  public init() {}

  public func unblock(
    domain: String, duration: TimeInterval?, scope: ServerScope
  ) async -> [UUID: Result<DomainUnblockOutcome, ServerError>] {
    unblockCallCount += 1
    unblockLastArgs = (domain, duration)
    unblockCalls.append(UnblockCall(domain: domain, duration: duration, scope: scope))
    if let unblockHandler { return await unblockHandler(domain, duration) }
    return unblockStub
  }

  public func ownsTemporaryUnblock(hostname: String) -> Bool {
    ownsTemporaryUnblockCallCount += 1
    return ownedHostnames.contains(hostname)
  }
}

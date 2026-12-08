import Foundation
import HoleberryCore

/// One `unblockHostname` call captured by `MockDomainUnblocking`.
public struct UnblockHostnameCall: Equatable, Sendable {
  public let hostname: String
  public let duration: TimeInterval?

  public init(hostname: String, duration: TimeInterval?) {
    self.hostname = hostname
    self.duration = duration
  }
}

/// Configurable mock implementing `DomainUnblocking` with stub injection and
/// call tracking.
@MainActor
public final class MockDomainUnblocking: DomainUnblocking {
  public var unblockStub: Result<[UUID: DomainUnblockOutcome], any Error> = .success([:])
  public var unblockHandler: ((String, TimeInterval) async throws -> [UUID: DomainUnblockOutcome])?
  public private(set) var unblockCallCount = 0
  public private(set) var unblockLastArgs: (domain: String, duration: TimeInterval)?

  public var addToAllowlistStub: [UUID: DomainUnblockOutcome] = [:]
  public var addToAllowlistHandler: ((String) async -> [UUID: DomainUnblockOutcome])?
  public private(set) var addToAllowlistCallCount = 0
  public private(set) var addToAllowlistLastArgs: String?

  public var unblockHostnameStub: [UUID: Result<DomainUnblockOutcome, ServerError>] = [:]
  public var unblockHostnameHandler:
    ((String, TimeInterval?) async -> [UUID: Result<DomainUnblockOutcome, ServerError>])?
  public private(set) var unblockHostnameCallCount = 0
  public private(set) var unblockHostnameCalls: [UnblockHostnameCall] = []
  public var ownedHostnames: Set<String> = []
  public private(set) var ownsTemporaryUnblockCallCount = 0

  public init() {}

  public func unblock(domain: String, duration: TimeInterval) async throws -> [UUID: DomainUnblockOutcome] {
    unblockCallCount += 1
    unblockLastArgs = (domain, duration)
    if let unblockHandler { return try await unblockHandler(domain, duration) }
    return try unblockStub.get()
  }

  public func addToAllowlist(domain: String) async -> [UUID: DomainUnblockOutcome] {
    addToAllowlistCallCount += 1
    addToAllowlistLastArgs = domain
    if let addToAllowlistHandler { return await addToAllowlistHandler(domain) }
    return addToAllowlistStub
  }

  public func unblockHostname(
    _ hostname: String, duration: TimeInterval?
  ) async -> [UUID: Result<DomainUnblockOutcome, ServerError>] {
    unblockHostnameCallCount += 1
    unblockHostnameCalls.append(UnblockHostnameCall(hostname: hostname, duration: duration))
    if let unblockHostnameHandler { return await unblockHostnameHandler(hostname, duration) }
    return unblockHostnameStub
  }

  public func ownsTemporaryUnblock(hostname: String) -> Bool {
    ownsTemporaryUnblockCallCount += 1
    return ownedHostnames.contains(hostname)
  }
}

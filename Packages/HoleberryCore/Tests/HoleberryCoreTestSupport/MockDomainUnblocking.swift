import Foundation
import HoleberryCore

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
}

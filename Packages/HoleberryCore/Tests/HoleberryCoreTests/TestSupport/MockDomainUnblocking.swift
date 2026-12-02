import Foundation

@testable import HoleberryCore

/// Configurable mock implementing `DomainUnblocking` with stub injection and
/// call tracking.
@MainActor
final class MockDomainUnblocking: DomainUnblocking {
  var unblockStub: Result<[UUID: DomainUnblockOutcome], any Error> = .success([:])
  var unblockHandler: ((String, TimeInterval) async throws -> [UUID: DomainUnblockOutcome])?
  private(set) var unblockCallCount = 0
  private(set) var unblockLastArgs: (domain: String, duration: TimeInterval)?

  var addToAllowlistStub: [UUID: DomainUnblockOutcome] = [:]
  var addToAllowlistHandler: ((String) async -> [UUID: DomainUnblockOutcome])?
  private(set) var addToAllowlistCallCount = 0
  private(set) var addToAllowlistLastArgs: String?

  func unblock(domain: String, duration: TimeInterval) async throws -> [UUID: DomainUnblockOutcome] {
    unblockCallCount += 1
    unblockLastArgs = (domain, duration)
    if let unblockHandler { return try await unblockHandler(domain, duration) }
    return try unblockStub.get()
  }

  func addToAllowlist(domain: String) async -> [UUID: DomainUnblockOutcome] {
    addToAllowlistCallCount += 1
    addToAllowlistLastArgs = domain
    if let addToAllowlistHandler { return await addToAllowlistHandler(domain) }
    return addToAllowlistStub
  }
}

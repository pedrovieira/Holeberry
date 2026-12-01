import Foundation

/// Multi-server domain unblocking operations.
@MainActor
public protocol DomainUnblocking: AnyObject {
  func unblock(domain: String, duration: TimeInterval) async throws -> [UUID: DomainUnblockOutcome]
  func addToAllowlist(domain: String) async -> [UUID: DomainUnblockOutcome]
}

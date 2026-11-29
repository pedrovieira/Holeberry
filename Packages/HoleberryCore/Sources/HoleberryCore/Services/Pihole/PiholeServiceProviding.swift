import Foundation

/// Application-facing Pi-hole operations, including temporary and permanent domain unblocking.
@MainActor
public protocol PiholeServiceProviding: PiholeAPIProviding {
  /// Swaps the client used for later calls. Calls already in flight finish on
  /// the previous client, which is logged out once they have all finished.
  func replaceConnection(with client: any PiholeAPIProviding)

  @discardableResult
  func unblockDomain(_ domain: String, duration: TimeInterval?) async throws -> DomainUnblockOutcome
}

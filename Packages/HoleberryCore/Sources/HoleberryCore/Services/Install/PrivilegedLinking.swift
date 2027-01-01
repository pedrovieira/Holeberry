import Foundation

/// Changes to links that need administrator rights.
public protocol PrivilegedLinking: Sendable {
  /// Creates the parent folder if needed, and replaces an old link only if its
  /// destination has `ownedSuffix`.
  func createLink(_ link: ManagedLink) async throws(ManagedLinkError)
  func removeLink(_ link: ManagedLink) async throws(ManagedLinkError)
}

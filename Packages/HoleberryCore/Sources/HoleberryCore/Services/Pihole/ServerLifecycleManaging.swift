import Foundation

/// Server configuration lifecycle operations.
@MainActor
public protocol ServerLifecycleManaging: AnyObject {
  func addServer(label: String?, icon: String?, url: String, credential: String) async throws

  @discardableResult
  // swiftlint:disable:next function_parameter_count
  func updateServer(
    id: UUID,
    label: String?,
    icon: String?,
    url: String,
    credential: String?,
    version: ServerVersion?
  ) -> Bool

  @discardableResult func deleteServer(id: UUID) -> Bool
  func verifyCredential(id: UUID, credential: String) async throws -> Bool
  func hasStoredCredential(id: UUID) -> Bool
  func closeAll() async
}

extension ServerLifecycleManaging {
  /// Updates a server without changing its detected version.
  @discardableResult
  public func updateServer(
    id: UUID,
    label: String?,
    icon: String?,
    url: String,
    credential: String?
  ) -> Bool {
    updateServer(id: id, label: label, icon: icon, url: url, credential: credential, version: nil)
  }
}

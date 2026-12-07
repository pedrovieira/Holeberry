import Foundation

/// Server configuration lifecycle operations.
@MainActor
public protocol ServerLifecycleManaging {
  func addServer(label: String?, icon: String?, url: String, credential: String, trust: ServerTrust?) async throws

  /// Probes the certificate at `url` without saving anything.
  ///
  /// Returns nil for a plain-HTTP URL, `.system` when the system trusts the
  /// certificate, and `.pinned(sha256:)` when the system rejected it.
  func checkCertificate(url: String) async throws -> ServerTrust?

  /// Applies an edit. A changed HTTPS URL needs a confirmed `trust` (from
  /// `checkCertificate`) or the update returns false and changes nothing.
  @discardableResult
  // swiftlint:disable:next function_parameter_count
  func updateServer(
    id: UUID,
    label: String?,
    icon: String?,
    url: String,
    credential: String?,
    version: ServerVersion?,
    trust: ServerTrust?
  ) -> Bool

  @discardableResult func deleteServer(id: UUID) -> Bool
  /// Overwrites a saved trust decision; callers must have the user's confirmation.
  ///
  /// `expectedURL` and `expectedTrust` are the values the user saw when they
  /// confirmed; a mismatch fails without saving.
  @discardableResult
  func replaceTrust(
    _ trust: ServerTrust,
    for id: UUID,
    expectedURL: String,
    expectedTrust: ServerTrust?
  ) -> Bool
  func verifyCredential(id: UUID, credential: String) async throws -> Bool
  func hasStoredCredential(id: UUID) -> Bool
  func closeAll() async
}

extension ServerLifecycleManaging {
  /// Adds a server without a user-confirmed trust decision.
  public func addServer(label: String?, icon: String?, url: String, credential: String) async throws {
    try await addServer(label: label, icon: icon, url: url, credential: credential, trust: nil)
  }

  /// Updates a server without changing its detected version or trust decision.
  ///
  /// A changed HTTPS URL needs a confirmed `trust` (from `checkCertificate`);
  /// without one the update returns false and changes nothing.
  @discardableResult
  public func updateServer(
    id: UUID,
    label: String?,
    icon: String?,
    url: String,
    credential: String?
  ) -> Bool {
    updateServer(id: id, label: label, icon: icon, url: url, credential: credential, version: nil, trust: nil)
  }
}

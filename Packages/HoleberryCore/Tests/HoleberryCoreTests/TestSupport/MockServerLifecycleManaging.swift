import Foundation

@testable import HoleberryCore

/// Configurable mock implementing `ServerLifecycleManaging` with stub injection
/// and call tracking.
@MainActor
final class MockServerLifecycleManaging: ServerLifecycleManaging {
  struct AddServerArgs {
    let label: String?
    let icon: String?
    let url: String
    let credential: String
  }

  struct UpdateServerArgs {
    let id: UUID
    let label: String?
    let icon: String?
    let url: String
    let credential: String?
    let version: ServerVersion?
  }

  var addServerStub: Result<Void, any Error> = .success(())
  var addServerHandler: ((String?, String?, String, String) async throws -> Void)?
  private(set) var addServerCallCount = 0
  private(set) var addServerLastArgs: AddServerArgs?

  var updateServerStub = true
  var updateServerHandler: ((UUID, String?, String?, String, String?, ServerVersion?) -> Bool)?
  private(set) var updateServerCallCount = 0
  private(set) var updateServerLastArgs: UpdateServerArgs?

  var deleteServerStub = true
  var deleteServerHandler: ((UUID) -> Bool)?
  private(set) var deleteServerCallCount = 0
  private(set) var deleteServerLastArgs: UUID?

  var verifyCredentialStub: Result<Bool, any Error> = .success(true)
  var verifyCredentialHandler: ((UUID, String) async throws -> Bool)?
  private(set) var verifyCredentialCallCount = 0
  private(set) var verifyCredentialLastArgs: (id: UUID, credential: String)?

  var hasStoredCredentialStub = false
  var hasStoredCredentialHandler: ((UUID) -> Bool)?
  private(set) var hasStoredCredentialCallCount = 0
  private(set) var hasStoredCredentialLastArgs: UUID?

  var closeAllHandler: (() async -> Void)?
  private(set) var closeAllCallCount = 0

  func addServer(label: String?, icon: String?, url: String, credential: String) async throws {
    addServerCallCount += 1
    addServerLastArgs = AddServerArgs(label: label, icon: icon, url: url, credential: credential)
    if let addServerHandler { return try await addServerHandler(label, icon, url, credential) }
    try addServerStub.get()
  }

  @discardableResult
  // swiftlint:disable:next function_parameter_count
  func updateServer(
    id: UUID,
    label: String?,
    icon: String?,
    url: String,
    credential: String?,
    version: ServerVersion?
  ) -> Bool {
    updateServerCallCount += 1
    updateServerLastArgs = UpdateServerArgs(
      id: id, label: label, icon: icon, url: url, credential: credential, version: version)
    if let updateServerHandler {
      return updateServerHandler(id, label, icon, url, credential, version)
    }
    return updateServerStub
  }

  @discardableResult
  func deleteServer(id: UUID) -> Bool {
    deleteServerCallCount += 1
    deleteServerLastArgs = id
    if let deleteServerHandler { return deleteServerHandler(id) }
    return deleteServerStub
  }

  func verifyCredential(id: UUID, credential: String) async throws -> Bool {
    verifyCredentialCallCount += 1
    verifyCredentialLastArgs = (id, credential)
    if let verifyCredentialHandler { return try await verifyCredentialHandler(id, credential) }
    return try verifyCredentialStub.get()
  }

  func hasStoredCredential(id: UUID) -> Bool {
    hasStoredCredentialCallCount += 1
    hasStoredCredentialLastArgs = id
    if let hasStoredCredentialHandler { return hasStoredCredentialHandler(id) }
    return hasStoredCredentialStub
  }

  func closeAll() async {
    closeAllCallCount += 1
    await closeAllHandler?()
  }
}

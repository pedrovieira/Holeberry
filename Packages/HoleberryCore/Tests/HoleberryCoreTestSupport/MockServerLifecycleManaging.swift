import Foundation
import HoleberryCore

/// Configurable mock implementing `ServerLifecycleManaging` with stub injection
/// and call tracking.
@MainActor
public final class MockServerLifecycleManaging: ServerLifecycleManaging {
  public struct AddServerArgs {
    public let label: String?
    public let icon: String?
    public let url: String
    public let credential: String

    public init(label: String?, icon: String?, url: String, credential: String) {
      self.label = label
      self.icon = icon
      self.url = url
      self.credential = credential
    }
  }

  public struct UpdateServerArgs {
    public let id: UUID
    public let label: String?
    public let icon: String?
    public let url: String
    public let credential: String?
    public let version: ServerVersion?

    public init(
      id: UUID,
      label: String?,
      icon: String?,
      url: String,
      credential: String?,
      version: ServerVersion?
    ) {
      self.id = id
      self.label = label
      self.icon = icon
      self.url = url
      self.credential = credential
      self.version = version
    }
  }

  public var addServerStub: Result<Void, any Error> = .success(())
  public var addServerHandler: ((String?, String?, String, String) async throws -> Void)?
  public private(set) var addServerCallCount = 0
  public private(set) var addServerLastArgs: AddServerArgs?

  public var updateServerStub = true
  public var updateServerHandler: ((UUID, String?, String?, String, String?, ServerVersion?) -> Bool)?
  public private(set) var updateServerCallCount = 0
  public private(set) var updateServerLastArgs: UpdateServerArgs?

  public var deleteServerStub = true
  public var deleteServerHandler: ((UUID) -> Bool)?
  public private(set) var deleteServerCallCount = 0
  public private(set) var deleteServerLastArgs: UUID?

  public var verifyCredentialStub: Result<Bool, any Error> = .success(true)
  public var verifyCredentialHandler: ((UUID, String) async throws -> Bool)?
  public private(set) var verifyCredentialCallCount = 0
  public private(set) var verifyCredentialLastArgs: (id: UUID, credential: String)?

  public var hasStoredCredentialStub = false
  public var hasStoredCredentialHandler: ((UUID) -> Bool)?
  public private(set) var hasStoredCredentialCallCount = 0
  public private(set) var hasStoredCredentialLastArgs: UUID?

  public var closeAllHandler: (() async -> Void)?
  public private(set) var closeAllCallCount = 0

  public init() {}

  public func addServer(label: String?, icon: String?, url: String, credential: String) async throws {
    addServerCallCount += 1
    addServerLastArgs = AddServerArgs(label: label, icon: icon, url: url, credential: credential)
    if let addServerHandler { return try await addServerHandler(label, icon, url, credential) }
    try addServerStub.get()
  }

  @discardableResult
  // swiftlint:disable:next function_parameter_count
  public func updateServer(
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
  public func deleteServer(id: UUID) -> Bool {
    deleteServerCallCount += 1
    deleteServerLastArgs = id
    if let deleteServerHandler { return deleteServerHandler(id) }
    return deleteServerStub
  }

  public func verifyCredential(id: UUID, credential: String) async throws -> Bool {
    verifyCredentialCallCount += 1
    verifyCredentialLastArgs = (id, credential)
    if let verifyCredentialHandler { return try await verifyCredentialHandler(id, credential) }
    return try verifyCredentialStub.get()
  }

  public func hasStoredCredential(id: UUID) -> Bool {
    hasStoredCredentialCallCount += 1
    hasStoredCredentialLastArgs = id
    if let hasStoredCredentialHandler { return hasStoredCredentialHandler(id) }
    return hasStoredCredentialStub
  }

  public func closeAll() async {
    closeAllCallCount += 1
    await closeAllHandler?()
  }
}

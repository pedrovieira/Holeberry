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
    public let trust: ServerTrust?

    public init(label: String?, icon: String?, url: String, credential: String, trust: ServerTrust?) {
      self.label = label
      self.icon = icon
      self.url = url
      self.credential = credential
      self.trust = trust
    }
  }

  public struct UpdateServerArgs {
    public let id: UUID
    public let label: String?
    public let icon: String?
    public let url: String
    public let credential: String?
    public let version: ServerVersion?
    public let trust: ServerTrust?

    public init(
      id: UUID,
      label: String?,
      icon: String?,
      url: String,
      credential: String?,
      version: ServerVersion?,
      trust: ServerTrust?
    ) {
      self.id = id
      self.label = label
      self.icon = icon
      self.url = url
      self.credential = credential
      self.version = version
      self.trust = trust
    }
  }

  public var addServerStub: Result<Void, any Error> = .success(())
  public var addServerHandler: ((String?, String?, String, String, ServerTrust?) async throws -> Void)?
  public private(set) var addServerCallCount = 0
  public private(set) var addServerLastArgs: AddServerArgs?

  public var checkCertificateStub: Result<ServerTrust?, any Error> = .success(nil)
  public var checkCertificateHandler: ((String) async throws -> ServerTrust?)?
  public private(set) var checkCertificateCallCount = 0
  public private(set) var checkCertificateLastURL: String?

  public var updateServerStub = true
  public var updateServerHandler: ((UUID, String?, String?, String, String?, ServerVersion?, ServerTrust?) -> Bool)?
  public private(set) var updateServerCallCount = 0
  public private(set) var updateServerLastArgs: UpdateServerArgs?

  public var replaceTrustStub = true
  public var replaceTrustHandler: ((ServerTrust, UUID, String, ServerTrust?) -> Bool)?
  public private(set) var replaceTrustCallCount = 0
  public private(set) var replaceTrustLastArgs:
    // swiftlint:disable:next large_tuple
    (trust: ServerTrust, id: UUID, expectedURL: String, expectedTrust: ServerTrust?)?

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

  public func addServer(
    label: String?,
    icon: String?,
    url: String,
    credential: String,
    trust: ServerTrust?
  ) async throws {
    addServerCallCount += 1
    addServerLastArgs = AddServerArgs(label: label, icon: icon, url: url, credential: credential, trust: trust)
    if let addServerHandler { return try await addServerHandler(label, icon, url, credential, trust) }
    try addServerStub.get()
  }

  public func checkCertificate(url: String) async throws -> ServerTrust? {
    checkCertificateCallCount += 1
    checkCertificateLastURL = url
    if let checkCertificateHandler { return try await checkCertificateHandler(url) }
    return try checkCertificateStub.get()
  }

  @discardableResult
  // swiftlint:disable:next function_parameter_count
  public func updateServer(
    id: UUID,
    label: String?,
    icon: String?,
    url: String,
    credential: String?,
    version: ServerVersion?,
    trust: ServerTrust?
  ) -> Bool {
    updateServerCallCount += 1
    updateServerLastArgs = UpdateServerArgs(
      id: id, label: label, icon: icon, url: url, credential: credential, version: version, trust: trust)
    if let updateServerHandler {
      return updateServerHandler(id, label, icon, url, credential, version, trust)
    }
    return updateServerStub
  }

  @discardableResult
  public func replaceTrust(_ trust: ServerTrust, for id: UUID, expectedURL: String, expectedTrust: ServerTrust?)
    -> Bool
  {
    replaceTrustCallCount += 1
    replaceTrustLastArgs = (trust, id, expectedURL, expectedTrust)
    if let replaceTrustHandler { return replaceTrustHandler(trust, id, expectedURL, expectedTrust) }
    return replaceTrustStub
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

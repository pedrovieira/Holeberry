import Foundation
import HoleberryCore

/// Configurable mock implementing `KeychainManaging` for unit tests.
public final class MockKeychainManager: KeychainManaging, @unchecked Sendable {
  /// Stored credentials keyed by server UUID string.
  public var storedCredentials: [String: String] = [:]

  /// If non-nil, all operations throw this error.
  public var errorStub: (any Error)?

  /// Operation-specific failures checked before `errorStub`.
  public var saveErrorStub: (any Error)?
  public var readErrorStub: (any Error)?
  public var deleteErrorStub: (any Error)?

  /// Per-server save failures, used to simulate a failure partway through a
  /// multi-server migration.
  public var saveErrorsByServerID: [UUID: any Error] = [:]

  public private(set) var saveCallCount = 0
  public private(set) var readCallCount = 0
  public private(set) var deleteCallCount = 0

  public var saveCredentialCallCount: Int { saveCallCount }
  public var readCredentialCallCount: Int { readCallCount }
  public var deleteCredentialCallCount: Int { deleteCallCount }
  public private(set) var lastSavedCredential: (credential: String, serverID: UUID)?
  public private(set) var lastReadServerID: UUID?
  public private(set) var lastDeletedServerID: UUID?

  public init() {}

  public func saveCredential(_ credential: String, for serverID: UUID) throws {
    saveCallCount += 1
    lastSavedCredential = (credential, serverID)
    if let error = saveErrorsByServerID[serverID] { throw error }
    if let saveErrorStub { throw saveErrorStub }
    if let errorStub { throw errorStub }
    storedCredentials[serverID.uuidString] = credential
  }

  public func readCredential(for serverID: UUID) throws -> String? {
    readCallCount += 1
    lastReadServerID = serverID
    if let readErrorStub { throw readErrorStub }
    if let errorStub { throw errorStub }
    return storedCredentials[serverID.uuidString]
  }

  public func deleteCredential(for serverID: UUID) throws {
    deleteCallCount += 1
    lastDeletedServerID = serverID
    if let deleteErrorStub { throw deleteErrorStub }
    if let errorStub { throw errorStub }
    storedCredentials.removeValue(forKey: serverID.uuidString)
  }
}

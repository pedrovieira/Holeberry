import Foundation
import HoleberryCore

/// Configurable mock implementing `ConnectionStoring` with in-memory backing
/// state, Result stubs for throwing operations, and call tracking.
///
/// Nothing here touches real defaults or the real Keychain. A handler wins when
/// set; otherwise a stub wins over the in-memory state, so a test can inject a
/// failure.
@MainActor
public final class MockConnectionStore: ConnectionStoring {
  public var servers: [ServerConfig] = []
  public var credentials: [UUID: String] = [:]

  public var readCredentialStub: Result<String?, any Error>?
  public var readCredentialHandler: ((UUID) throws -> String?)?
  public var saveCredentialStub: Result<Void, any Error>?
  public var deleteCredentialStub: Result<Void, any Error>?

  public private(set) var loadServersCallCount = 0
  public private(set) var saveServersCallCount = 0
  public private(set) var saveServersLastArgs: [ServerConfig]?

  public private(set) var readCredentialCallCount = 0
  public private(set) var readCredentialLastServerID: UUID?
  public private(set) var saveCredentialCallCount = 0
  public private(set) var saveCredentialLastArgs: (credential: String, serverID: UUID)?
  public private(set) var deleteCredentialCallCount = 0
  public private(set) var deleteCredentialLastServerID: UUID?

  public init() {}

  // MARK: - Server configurations

  public func loadServers() -> [ServerConfig] {
    loadServersCallCount += 1
    return servers
  }

  public func saveServers(_ servers: [ServerConfig]) {
    saveServersCallCount += 1
    saveServersLastArgs = servers
    self.servers = servers
  }

  public func removeServer(id: UUID) throws {
    try deleteCredential(for: id)
    saveServers(servers.filter { $0.id != id })
  }

  // MARK: - Credentials

  public func readCredential(for serverID: UUID) throws -> String? {
    readCredentialCallCount += 1
    readCredentialLastServerID = serverID
    if let readCredentialHandler { return try readCredentialHandler(serverID) }
    if let stub = readCredentialStub {
      return try stub.get()
    }
    return credentials[serverID]
  }

  public func saveCredential(_ credential: String, for serverID: UUID) throws {
    saveCredentialCallCount += 1
    saveCredentialLastArgs = (credential, serverID)
    if let stub = saveCredentialStub {
      try stub.get()
    }
    credentials[serverID] = credential
  }

  public func deleteCredential(for serverID: UUID) throws {
    deleteCredentialCallCount += 1
    deleteCredentialLastServerID = serverID
    if let stub = deleteCredentialStub {
      try stub.get()
    }
    credentials.removeValue(forKey: serverID)
  }
}

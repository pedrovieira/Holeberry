import Foundation

@testable import HoleberryCore

/// Configurable mock implementing `ConnectionStoring` with in-memory backing
/// state, Result stubs for throwing operations, and call tracking.
///
/// Nothing here touches real defaults or the real Keychain. A handler wins when
/// set; otherwise a stub wins over the in-memory state, so a test can inject a
/// failure.
@MainActor
final class MockConnectionStore: ConnectionStoring {
  var servers: [ServerConfig] = []
  var credentials: [UUID: String] = [:]

  var readCredentialStub: Result<String?, any Error>?
  var readCredentialHandler: ((UUID) throws -> String?)?
  var saveCredentialStub: Result<Void, any Error>?
  var deleteCredentialStub: Result<Void, any Error>?

  private(set) var loadServersCallCount = 0
  private(set) var saveServersCallCount = 0
  private(set) var saveServersLastArgs: [ServerConfig]?

  private(set) var readCredentialCallCount = 0
  private(set) var readCredentialLastServerID: UUID?
  private(set) var saveCredentialCallCount = 0
  private(set) var saveCredentialLastArgs: (credential: String, serverID: UUID)?
  private(set) var deleteCredentialCallCount = 0
  private(set) var deleteCredentialLastServerID: UUID?

  // MARK: - Server configurations

  func loadServers() -> [ServerConfig] {
    loadServersCallCount += 1
    return servers
  }

  func saveServers(_ servers: [ServerConfig]) {
    saveServersCallCount += 1
    saveServersLastArgs = servers
    self.servers = servers
  }

  func removeServer(id: UUID) throws {
    try deleteCredential(for: id)
    saveServers(servers.filter { $0.id != id })
  }

  // MARK: - Credentials

  func readCredential(for serverID: UUID) throws -> String? {
    readCredentialCallCount += 1
    readCredentialLastServerID = serverID
    if let readCredentialHandler { return try readCredentialHandler(serverID) }
    if let stub = readCredentialStub {
      return try stub.get()
    }
    return credentials[serverID]
  }

  func saveCredential(_ credential: String, for serverID: UUID) throws {
    saveCredentialCallCount += 1
    saveCredentialLastArgs = (credential, serverID)
    if let stub = saveCredentialStub {
      try stub.get()
    }
    credentials[serverID] = credential
  }

  func deleteCredential(for serverID: UUID) throws {
    deleteCredentialCallCount += 1
    deleteCredentialLastServerID = serverID
    if let stub = deleteCredentialStub {
      try stub.get()
    }
    credentials.removeValue(forKey: serverID)
  }
}

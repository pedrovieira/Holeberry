import Defaults
import Foundation

// MARK: - Shared Server List Read

/// One lenient read of the saved server list.
///
/// An unreadable value reads as `[]`. Startup reports it separately and blocks
/// editing before any save can replace it.
enum ServerListReading {
  static func loadServers(from suite: UserDefaults) -> [ServerConfig] {
    Defaults[.servers(suite: suite)]
  }
}

// MARK: - Connection Store

/// Stores server configurations and their credentials.
///
/// Server lists come from the servers suite. Credentials live in the Keychain,
/// keyed by server UUID. An explicit connection deletion also removes the
/// original migrated password, if a legacy Keychain is supplied.
@MainActor
public final class ConcreteConnectionStore: ConnectionStoring {
  private let serversSuite: UserDefaults
  private let keychain: any KeychainManaging
  private let legacyKeychain: (any KeychainManaging)?

  /// - Parameters:
  ///   - serversSuite: Backing store for server configurations.
  ///   - keychain: Credential storage, keyed by server UUID.
  ///   - legacyKeychain: Original credential store for a migrated connection.
  public init(
    serversSuite: UserDefaults,
    keychain: any KeychainManaging,
    legacyKeychain: (any KeychainManaging)? = nil
  ) {
    self.serversSuite = serversSuite
    self.keychain = keychain
    self.legacyKeychain = legacyKeychain
  }

  // MARK: - Server configurations

  public func loadServers() -> [ServerConfig] {
    ServerListReading.loadServers(from: serversSuite)
  }

  public func saveServers(_ servers: [ServerConfig]) {
    Defaults[.servers(suite: serversSuite)] = servers
  }

  public func removeServer(id: UUID) throws {
    try legacyKeychain?.deleteCredential(for: id)
    try keychain.deleteCredential(for: id)
    saveServers(loadServers().filter { $0.id != id })
  }

  // MARK: - Credentials

  public func readCredential(for serverID: UUID) throws -> String? {
    try keychain.readCredential(for: serverID)
  }

  public func saveCredential(_ credential: String, for serverID: UUID) throws {
    try keychain.saveCredential(credential, for: serverID)
  }

  public func deleteCredential(for serverID: UUID) throws {
    try keychain.deleteCredential(for: serverID)
  }
}

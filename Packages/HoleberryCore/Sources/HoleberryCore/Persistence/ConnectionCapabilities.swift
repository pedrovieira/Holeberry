import Foundation

// MARK: - Server Reading

/// Reads the saved Pi-hole server list.
@MainActor
public protocol ServerReading {
  func loadServers() -> [ServerConfig]
}

// MARK: - Connection Reading

/// Reads server configurations and their credentials.
@MainActor
public protocol ConnectionReading: ServerReading {
  func readCredential(for serverID: UUID) throws -> String?
}

// MARK: - Connection Storing

/// Reads and writes server configurations and their credentials.
@MainActor
public protocol ConnectionStoring: ConnectionReading {
  func saveServers(_ servers: [ServerConfig])
  func removeServer(id: UUID) throws
  func saveCredential(_ credential: String, for serverID: UUID) throws
  func deleteCredential(for serverID: UUID) throws
}

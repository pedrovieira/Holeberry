import Foundation
import OSLog

// MARK: - Unavailable Connection Store

/// Connections for a launch where startup found no usable store.
///
/// It reports no connections and refuses every change. Startup blocks editing
/// in this state, so a refused write signals a defect rather than a user path.
@MainActor
public struct UnavailableConnectionStore: ConnectionStoring {
  private let logger = Logger(subsystem: Logger.appSubsystem, category: "storage")

  public init() {}

  public func loadServers() -> [ServerConfig] { [] }

  public func saveServers(_ servers: [ServerConfig]) {
    logger.error("Refused to save servers: no storage is available for this launch.")
  }

  public func removeServer(id: UUID) throws {
    throw HoleberryError.storageUnavailable
  }

  public func readCredential(for serverID: UUID) throws -> String? {
    throw HoleberryError.storageUnavailable
  }

  public func saveCredential(_ credential: String, for serverID: UUID) throws {
    throw HoleberryError.storageUnavailable
  }

  public func deleteCredential(for serverID: UUID) throws {
    throw HoleberryError.storageUnavailable
  }
}

import Foundation
import HoleberryCore

/// Configurable mock implementing `TempUnblockStoring` with in-memory backing
/// state and call tracking.
///
/// Nothing here touches real defaults. A missing entry reads as no records.
@MainActor
public final class MockTempUnblockStore: TempUnblockStoring {
  public var temporaryUnblocks: [UUID: [TempUnblockRecord]] = [:]

  public private(set) var loadTemporaryUnblocksCallCount = 0
  public private(set) var loadTemporaryUnblocksLastServerID: UUID?
  public private(set) var saveTemporaryUnblocksCallCount = 0
  public private(set) var saveTemporaryUnblocksLastArgs: (records: [TempUnblockRecord], serverID: UUID)?
  public private(set) var removeTemporaryUnblocksCallCount = 0
  public private(set) var removeTemporaryUnblocksLastServerID: UUID?

  public init() {}

  // MARK: - Temporary unblock records

  public func loadTemporaryUnblocks(for serverID: UUID) -> [TempUnblockRecord] {
    loadTemporaryUnblocksCallCount += 1
    loadTemporaryUnblocksLastServerID = serverID
    return temporaryUnblocks[serverID] ?? []
  }

  public func saveTemporaryUnblocks(_ records: [TempUnblockRecord], for serverID: UUID) {
    saveTemporaryUnblocksCallCount += 1
    saveTemporaryUnblocksLastArgs = (records, serverID)
    temporaryUnblocks[serverID] = records
  }

  public func removeTemporaryUnblocks(for serverID: UUID) {
    removeTemporaryUnblocksCallCount += 1
    removeTemporaryUnblocksLastServerID = serverID
    temporaryUnblocks[serverID] = nil
  }
}

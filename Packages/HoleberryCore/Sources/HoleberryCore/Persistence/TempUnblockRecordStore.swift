import Foundation

/// Owns the saved temporary-unblock records of one server.
///
/// Every mutation reads storage first and then applies a single change, so two
/// connections for the same server id can never publish stale snapshots over
/// each other. There is deliberately no API for writing an arbitrary list: the
/// only whole-list write is `replaceAll`, for records the caller just read.
@MainActor
public struct TempUnblockRecordStore {
  public let serverID: UUID
  private let storage: any AppStorageProviding

  public init(serverID: UUID, storage: any AppStorageProviding) {
    self.serverID = serverID
    self.storage = storage
  }

  public func all() -> [TempUnblockRecord] {
    storage.loadTemporaryUnblocks(for: serverID)
  }

  /// Writes `record` by token, inserting it when it is absent.
  public func upsert(_ record: TempUnblockRecord) {
    mutate { records in
      if let index = records.firstIndex(where: { $0.uuid == record.uuid }) {
        records[index] = record
      } else {
        records.append(record)
      }
    }
  }

  public func removeAll(where predicate: (TempUnblockRecord) -> Bool) {
    mutate { records in records.removeAll(where: predicate) }
  }

  /// Persists a list the caller just read, used for the domain normalization
  /// performed at startup.
  public func replaceAll(_ records: [TempUnblockRecord]) {
    storage.saveTemporaryUnblocks(records, for: serverID)
  }

  private func mutate(_ change: (inout [TempUnblockRecord]) -> Void) {
    let stored = all()
    var updated = stored
    change(&updated)
    guard updated != stored else { return }
    storage.saveTemporaryUnblocks(updated, for: serverID)
  }
}

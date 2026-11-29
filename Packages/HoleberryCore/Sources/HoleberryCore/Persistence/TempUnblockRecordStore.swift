import Foundation

/// Owns the saved temporary-unblock records of one server.
///
/// Every mutation reads storage first and applies a single change, so two
/// connections for the same server id can never publish stale snapshots over
/// each other. The conditional operations add a second requirement: the stored
/// record must still be unchanged, so a connection acting on a record that
/// another one has renewed or dropped does nothing.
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

  /// Replaces `expected` only while it is still stored unchanged. Returns false
  /// when another connection renewed or removed it in the meantime.
  @discardableResult
  public func replace(_ expected: TempUnblockRecord, with updated: TempUnblockRecord) -> Bool {
    mutateReturning { records in
      guard
        let index = records.firstIndex(where: { $0.uuid == expected.uuid }),
        records[index] == expected
      else { return false }
      records[index] = updated
      return true
    }
  }

  /// Whether `expected` is still stored unchanged.
  public func contains(_ expected: TempUnblockRecord) -> Bool {
    all().contains(expected)
  }

  /// Removes `expected` only while it is still stored unchanged.
  @discardableResult
  public func remove(_ expected: TempUnblockRecord) -> Bool {
    mutateReturning { records in
      guard records.contains(expected) else { return false }
      records.removeAll { $0 == expected }
      return true
    }
  }

  public func removeAll(where predicate: (TempUnblockRecord) -> Bool) {
    mutate { records in records.removeAll(where: predicate) }
  }

  /// Maps every stored record, reading first. Used for the startup
  /// normalization, which is the only change that applies to the whole list.
  public func mapAll(_ transform: (TempUnblockRecord) -> TempUnblockRecord) {
    mutate { records in records = records.map(transform) }
  }

  private func mutate(_ change: (inout [TempUnblockRecord]) -> Void) {
    mutateReturning { records in
      change(&records)
      return true
    }
  }

  @discardableResult
  private func mutateReturning(_ change: (inout [TempUnblockRecord]) -> Bool) -> Bool {
    let stored = all()
    var updated = stored
    guard change(&updated), updated != stored else { return false }
    storage.saveTemporaryUnblocks(updated, for: serverID)
    return true
  }
}

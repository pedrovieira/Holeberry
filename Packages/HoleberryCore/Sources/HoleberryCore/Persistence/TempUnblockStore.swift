import Defaults
import Foundation

// MARK: - Temporary Unblock Storing

/// Reads and writes temporary-unblock records for one server.
@MainActor
public protocol TempUnblockStoring {
  func loadTemporaryUnblocks(for serverID: UUID) -> [TempUnblockRecord]
  func saveTemporaryUnblocks(_ records: [TempUnblockRecord], for serverID: UUID)
  func removeTemporaryUnblocks(for serverID: UUID)
}

// MARK: - Temporary Unblock Store

/// Stores temporary-unblock records in one defaults suite.
@MainActor
public final class ConcreteTempUnblockStore: TempUnblockStoring {
  private let suite: UserDefaults

  /// - Parameter suite: Backing store for temporary-unblock records.
  public init(suite: UserDefaults) {
    self.suite = suite
  }

  public func loadTemporaryUnblocks(for serverID: UUID) -> [TempUnblockRecord] {
    Defaults[.tempUnblocks(for: serverID, suite: suite)]
  }

  public func saveTemporaryUnblocks(_ records: [TempUnblockRecord], for serverID: UUID) {
    Defaults[.tempUnblocks(for: serverID, suite: suite)] = records
  }

  public func removeTemporaryUnblocks(for serverID: UUID) {
    Defaults.reset(.tempUnblocks(for: serverID, suite: suite))
  }
}

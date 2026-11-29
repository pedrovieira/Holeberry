import Defaults
import Foundation

public struct TempUnblockRecord: Codable, Equatable, Identifiable, Sendable {
  public let domain: String
  public let uuid: String
  public let startDateUTC: Date
  public let durationSeconds: TimeInterval
  public var pendingRemoval: Bool = false
  public var retryCount: Int = 0

  public var id: String { uuid }
}

extension TempUnblockRecord: Defaults.Serializable {}

extension TempUnblockRecord {
  /// The record with its domain in canonical form. Persisted domains are
  /// normalized whenever an application-mode connection is created, so later
  /// comparisons match what the server holds.
  var normalizingDomain: TempUnblockRecord {
    TempUnblockRecord(
      domain: PiholeDomain.identity(domain),
      uuid: uuid,
      startDateUTC: startDateUTC,
      durationSeconds: durationSeconds,
      pendingRemoval: pendingRemoval,
      retryCount: retryCount
    )
  }
}

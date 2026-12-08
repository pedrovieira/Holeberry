import Foundation

/// Query handling inferred from an entry or recent history.
public enum DomainQueryHandling: Equatable, Sendable {
  case ruleBlocked
  case permitted
  case upstreamBlocked
  case inconclusive
  /// No matching entries in a complete history.
  case noHistory
}

public struct DomainQueryEntry: Equatable, Sendable {
  public let domain: String
  public let timestamp: Date
  public let queryType: String
  public let clientIP: String
  public let handling: DomainQueryHandling
  public let status: String
  public let reply: String?

  public init(
    domain: String,
    timestamp: Date,
    queryType: String,
    clientIP: String,
    handling: DomainQueryHandling,
    status: String,
    reply: String?
  ) {
    self.domain = domain
    self.timestamp = timestamp
    self.queryType = queryType
    self.clientIP = clientIP
    self.handling = handling
    self.status = status
    self.reply = reply
  }
}

public struct DomainQueryHistory: Equatable, Sendable {
  public let entries: [DomainQueryEntry]

  /// Whether all API-exposed history was read for the requested hostname, client and time window.
  /// Incomplete history cannot rule out blocking; Pi-hole may hide queries even when this is true.
  public let isComplete: Bool

  public init(entries: [DomainQueryEntry], isComplete: Bool) {
    self.entries = entries
    self.isComplete = isComplete
  }
}

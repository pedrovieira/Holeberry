import Foundation

struct V6BlockingResponse: Decodable {
  let blocking: String?
  let timer: TimeInterval?
}

enum V6QueryStatus {
  /// Status codes for blocks from Pi-hole's own rules. An allow entry can lift these blocks.
  static let ruleBlocked: Set<String> = [
    "GRAVITY",
    "REGEX",
    "DENYLIST",
    "GRAVITY_CNAME",
    "REGEX_CNAME",
    "DENYLIST_CNAME"
  ]
}

struct V6QueriesResponse: Decodable {
  let queries: [V6QueryEntry]
}

struct V6QueryEntry: Decodable {
  let domain: String
  let time: Double
  let client: V6ClientInfo
  let status: String?
}

struct V6ClientInfo: Decodable {
  let ipAddress: String

  enum CodingKeys: String, CodingKey {
    case ipAddress = "ip"
  }
}

struct V6AddDomainBody: Encodable {
  let domain: String
  let comment: String?
}

struct V6SetBlockingBody: Encodable {
  let blocking: Bool
  let timer: TimeInterval?
}

public struct DomainsResponse: Decodable {
  let domains: [DomainEntry]
}

/// `/api/stats/summary` response. `gravity` is optional because some FTL
/// builds omit it; `last_update` is 0 before the first gravity run.
struct V6SummaryResponse: Decodable {
  let queries: V6SummaryQueries
  let gravity: V6SummaryGravity?
}

struct V6SummaryGravity: Decodable {
  let lastUpdate: Double?

  enum CodingKeys: String, CodingKey {
    case lastUpdate = "last_update"
  }
}

struct V6SummaryQueries: Decodable {
  let total: Int
  let blocked: Int
}

/// `/api/history` response with 10-minute query counts.
struct V6HistoryResponse: Decodable {
  let history: [V6HistorySlot]
}

struct V6HistorySlot: Decodable {
  let timestamp: Double
  let total: Int
  let blocked: Int
}

/// `/api/stats/top_domains` response. `blocked_queries` is ignored: it is -1 when domains are hidden.
struct V6TopDomainsResponse: Decodable {
  let domains: [V6TopDomain]
}

struct V6TopDomain: Decodable {
  let domain: String
  let count: Int
}

/// `/api/stats/top_clients` response. `total_queries` and `blocked_queries` are ignored.
struct V6TopClientsResponse: Decodable {
  let clients: [V6TopClient]
}

struct V6TopClient: Decodable {
  let name: String?
  let ipAddress: String
  let count: Int

  enum CodingKeys: String, CodingKey {
    case name
    case ipAddress = "ip"
    case count
  }
}

/// Domain POST replies include per-item results even when the HTTP status is 201.
struct V6DomainAddResponse: Decodable {
  let processed: V6DomainAddProcessed

  static func isDuplicateError(_ message: String?) -> Bool {
    guard let message else { return false }
    return message == "UNIQUE constraint failed: domainlist.domain, domainlist.type"
      || message == "The item is already present"
  }
}

struct V6DomainAddProcessed: Decodable {
  let success: [V6DomainAddItem]
  let errors: [V6DomainAddItem]
}

struct V6DomainAddItem: Decodable {
  let item: String
  let error: String?
}

/// Newer FTL versions report failed inserts through the top-level error object.
struct V6DomainAddErrorResponse: Decodable {
  let error: V6DomainAddErrorDetails
}

struct V6DomainAddErrorDetails: Decodable {
  let key: String
  let hint: String?
}

/// Version-tolerant metadata; a missing cursor must not permit unstable pagination.
struct V6DomainQueryHistoryResponse: Decodable {
  let queries: [V6DomainQueryRow]
  let cursor: Int?
  let recordsFiltered: Int?
  let cursorWasNull: Bool

  enum CodingKeys: String, CodingKey {
    case queries, cursor, recordsFiltered
  }

  init(from decoder: any Decoder) throws {
    let container = try decoder.container(keyedBy: CodingKeys.self)
    queries = try container.decode([V6DomainQueryRow].self, forKey: .queries)
    cursor = try container.decodeIfPresent(Int.self, forKey: .cursor)
    recordsFiltered = try container.decodeIfPresent(Int.self, forKey: .recordsFiltered)
    cursorWasNull = container.contains(.cursor) && cursor == nil
    guard cursor.map({ $0 >= 0 }) != false, recordsFiltered.map({ $0 >= 0 }) != false else {
      throw ServerError.decoding("Domain query history has invalid pagination metadata")
    }
  }
}

struct V6DomainQueryRow: Decodable {
  let domain: String
  let time: Double
  let type: String
  let status: String?
  let client: V6ClientInfo
  let reply: V6DomainQueryReply?

  enum CodingKeys: String, CodingKey {
    case domain, time, type, status, client, reply
  }

  init(from decoder: any Decoder) throws {
    let container = try decoder.container(keyedBy: CodingKeys.self)
    let hostname = try container.decode(String.self, forKey: .domain)
    domain = try PiholeDomain.validatedIdentity(hostname.hasSuffix(".") ? String(hostname.dropLast()) : hostname)
    time = try container.decode(Double.self, forKey: .time)
    type = try container.decode(String.self, forKey: .type).uppercased()
    status = try container.decodeIfPresent(String.self, forKey: .status)
    client = try container.decode(V6ClientInfo.self, forKey: .client)
    reply = try container.decodeIfPresent(V6DomainQueryReply.self, forKey: .reply)
    guard time.isFinite, !type.isEmpty, !client.ipAddress.isEmpty else {
      throw ServerError.decoding("Domain query history has an invalid required field")
    }
  }

  var entry: DomainQueryEntry {
    DomainQueryEntry(
      domain: domain,
      timestamp: Date(timeIntervalSince1970: time),
      queryType: type,
      clientIP: client.ipAddress,
      handling: handling,
      status: status ?? "UNKNOWN",
      reply: reply?.type)
  }

  private var handling: DomainQueryHandling {
    switch status {
    case let status? where V6QueryStatus.ruleBlocked.contains(status):
      return .ruleBlocked
    case "EXTERNAL_BLOCKED_IP", "EXTERNAL_BLOCKED_NULL", "EXTERNAL_BLOCKED_NXRA", "EXTERNAL_BLOCKED_EDE15":
      return .upstreamBlocked
    case "FORWARDED", "CACHE", "CACHE_STALE", "RETRIED", "RETRIED_DNSSEC":
      guard let reply = reply?.type,
        ["NODATA", "NXDOMAIN", "CNAME", "IP", "DOMAIN", "RRNAME", "OTHER", "BLOB"].contains(reply)
      else { return .inconclusive }
      return .permitted
    default: return .inconclusive
    }
  }
}

struct V6DomainQueryReply: Decodable {
  let type: String?
}

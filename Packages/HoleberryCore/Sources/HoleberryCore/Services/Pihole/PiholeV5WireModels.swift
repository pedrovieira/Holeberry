import Foundation

enum V5QueryStatus: String {
  case gravity = "1"
  case wildcard = "4"
  case exactBlocklist = "5"
  case upstreamBlockedIP = "6"
  case upstreamBlockedNull = "7"
  case upstreamBlockedNXRA = "8"
  case gravityCNAME = "9"
  case regexCNAME = "10"
  case exactBlocklistCNAME = "11"
  case upstreamBlockedEDE15 = "18"

  /// Status codes for blocks from Pi-hole's own rules. An allow entry can lift these blocks.
  static let ruleBlocked: Set<String> = [
    V5QueryStatus.gravity.rawValue,
    V5QueryStatus.wildcard.rawValue,  // regex
    V5QueryStatus.exactBlocklist.rawValue,
    V5QueryStatus.gravityCNAME.rawValue,
    V5QueryStatus.regexCNAME.rawValue,
    V5QueryStatus.exactBlocklistCNAME.rawValue
  ]

  /// Status codes for upstream resolver blocks. An allow entry cannot lift these blocks.
  static let upstreamBlocked: Set<String> = [
    V5QueryStatus.upstreamBlockedIP.rawValue,
    V5QueryStatus.upstreamBlockedNull.rawValue,
    V5QueryStatus.upstreamBlockedNXRA.rawValue,
    V5QueryStatus.upstreamBlockedEDE15.rawValue
  ]
}

/// A v5 status reply. `FTLnotrunning` is the wire spelling for a stopped FTL daemon.
struct V5StatusResponse: Decodable {
  let status: String?
  let ftlNotRunning: Bool?

  enum CodingKeys: String, CodingKey {
    case status
    case ftlNotRunning = "FTLnotrunning"
  }
}

/// `/admin/api.php?list=…` response — v5 wraps the domain rows in a `data` array.
struct V5DomainsResponse: Decodable {
  let data: [DomainEntry]
}

/// v5 add/delete replies use a success flag and an optional message.
struct V5DomainMutationResponse: Decodable {
  let success: Bool
  let message: String?

  func addOutcome(for domain: String) throws -> DomainAddOutcome {
    if message == "Added \(domain)" {
      return .added
    }
    if message == "Not adding \(domain) as it is already on the list" {
      return .alreadyPresent
    }
    throw ServerError.decoding("Domain add did not confirm whether the entry was created")
  }
}

/// `/admin/api.php?summaryRaw` response. v5 serves the FTL stats with
/// float values and snake_case keys.
struct V5SummaryResponse: Decodable {
  let dnsQueriesToday: Double
  let adsBlockedToday: Double
  let gravityLastUpdated: V5GravityLastUpdated?

  enum CodingKeys: String, CodingKey {
    case dnsQueriesToday = "dns_queries_today"
    case adsBlockedToday = "ads_blocked_today"
    case gravityLastUpdated = "gravity_last_updated"
  }
}

struct V5GravityLastUpdated: Decodable {
  let fileExists: Bool
  let absolute: Double?

  enum CodingKeys: String, CodingKey {
    case fileExists = "file_exists"
    case absolute
  }
}

/// `/admin/api.php?overTimeData10mins` response. Each field is an object keyed
/// by Unix timestamp, or an empty array when there is no data.
struct V5OverTimeResponse: Decodable {
  let domainsOverTime: [String: Int]
  let adsOverTime: [String: Int]

  enum CodingKeys: String, CodingKey {
    case domainsOverTime = "domains_over_time"
    case adsOverTime = "ads_over_time"
  }

  init(from decoder: any Decoder) throws {
    let container = try decoder.container(keyedBy: CodingKeys.self)
    domainsOverTime = try container.decodeCounts(forKey: .domainsOverTime)
    adsOverTime = try container.decodeCounts(forKey: .adsOverTime)
  }
}

extension KeyedDecodingContainer {
  func decodeCounts(forKey key: Key) throws -> [String: Int] {
    do {
      return try decode([String: Int].self, forKey: key)
    } catch {
      let array = try nestedUnkeyedContainer(forKey: key)
      guard array.isAtEnd else {
        throw DecodingError.dataCorruptedError(
          forKey: key,
          in: self,
          debugDescription: "Expected an object or an empty array")
      }
      return [:]
    }
  }
}

/// `/admin/api.php?topItems=…` response. `top_ads` is an object keyed by domain,
/// or an empty array when there is no data.
struct V5TopItemsResponse: Decodable {
  let topAds: [String: Int]?
  let ftlNotRunning: Bool?

  enum CodingKeys: String, CodingKey {
    case topAds = "top_ads"
    case ftlNotRunning = "FTLnotrunning"
  }

  init(from decoder: any Decoder) throws {
    let container = try decoder.container(keyedBy: CodingKeys.self)
    ftlNotRunning = try container.decodeIfPresent(Bool.self, forKey: .ftlNotRunning)
    topAds = container.contains(.topAds) ? try container.decodeCounts(forKey: .topAds) : nil
  }
}

/// `/admin/api.php?topClients=…&topClientsBlocked=…` response. Both maps are objects
/// keyed by client, or empty arrays when there is no data.
struct V5TopClientsResponse: Decodable {
  let topSources: [String: Int]?
  let topSourcesBlocked: [String: Int]?
  let ftlNotRunning: Bool?

  enum CodingKeys: String, CodingKey {
    case topSources = "top_sources"
    case topSourcesBlocked = "top_sources_blocked"
    case ftlNotRunning = "FTLnotrunning"
  }

  init(from decoder: any Decoder) throws {
    let container = try decoder.container(keyedBy: CodingKeys.self)
    ftlNotRunning = try container.decodeIfPresent(Bool.self, forKey: .ftlNotRunning)
    topSources = container.contains(.topSources) ? try container.decodeCounts(forKey: .topSources) : nil
    if container.contains(.topSourcesBlocked) {
      topSourcesBlocked = try container.decodeCounts(forKey: .topSourcesBlocked)
    } else {
      topSourcesBlocked = nil
    }
  }
}

/// A v5 credential probe reply. `querytypes` exists only when the token passes;
/// it can be an object or an empty array, so its contents are not decoded.
/// `error` carries an FTL failure that the web layer reports with HTTP 200.
struct V5CredentialProbeResponse: Decodable {
  let querytypes: V5PresentJSONValue?
  let ftlNotRunning: Bool?
  let error: String?

  enum CodingKeys: String, CodingKey {
    case querytypes
    case ftlNotRunning = "FTLnotrunning"
    case error
  }
}

/// Decodes any JSON value. Used only to detect that a key is present.
struct V5PresentJSONValue: Decodable {
  init(from decoder: any Decoder) throws {}
}

/// `/admin/api.php?getAllQueries` response. The web layer wraps the rows
/// (heterogeneous arrays of strings/numbers) in a `data` object.
struct V5RecentQueriesResponse: Decodable {
  let data: [[V5QueryCell]]

  /// Rows with a missing or non-Unix timestamp are dropped.
  var rows: [V5RecentQueryRow] {
    data.compactMap(V5RecentQueryRow.init(cells:))
  }
}

/// A `getAllQueries` row decoded for the recent-blocked list.
struct V5RecentQueryRow {
  let timestamp: Date
  let domain: String
  let client: String
  let status: String

  /// `nil` when the row is too short or its time is not Unix seconds.
  init?(cells: [V5QueryCell]) {
    guard cells.count >= 5, let timestamp = cells[0].unixDate else { return nil }
    self.timestamp = timestamp
    domain = cells[2].stringValue
    client = cells[3].stringValue
    status = cells[4].stringValue
  }
}

/// A single cell of v5's `getAllQueries` rows, which mix strings and numbers.
enum V5QueryCell: Decodable {
  case string(String)
  case number(Double)
  case bool(Bool)
  case null

  init(from decoder: any Decoder) throws {
    let container = try decoder.singleValueContainer()
    if let value = try? container.decode(String.self) {
      self = .string(value)
    } else if let value = try? container.decode(Double.self) {
      self = .number(value)
    } else if let value = try? container.decode(Bool.self) {
      self = .bool(value)
    } else {
      self = .null
    }
  }

  /// String form, mirroring `"\(cell)"` on the serialized value.
  var stringValue: String {
    switch self {
    case .string(let value): return value
    case .number(let value):
      return Int(exactly: value).map(String.init) ?? String(value)
    case .bool(let value): return value ? "true" : "false"
    case .null: return ""
    }
  }

  /// v5 FTL sends query times as Unix seconds, as a string or a number.
  var unixDate: Date? {
    guard let seconds = Double(stringValue), seconds.isFinite else { return nil }
    return Date(timeIntervalSince1970: seconds)
  }
}

/// Separate from the display decoder: decision evidence never substitutes the current date.
struct V5DomainQueryHistoryResponse: Decodable {
  let data: [V5DomainQueryRow]
}

struct V5ClientNamesResponse: Decodable {
  let clients: [V5ClientName]
}

struct V5ClientName: Decodable {
  let name: String
  let ipAddress: String

  enum CodingKeys: String, CodingKey {
    case name
    case ipAddress = "ip"
  }
}

struct V5DomainQueryRow: Decodable {
  private static let answeredStatuses: Set<String> = [
    "2",  // forwarded
    "3",  // cache
    "12",  // retried
    "13",  // retried DNSSEC
    "17"  // cache stale
  ]
  private static let permittedReplies: Set<String> = [
    "1",  // NODATA
    "2",  // NXDOMAIN
    "3",  // CNAME
    "4",  // IP
    "5",  // DOMAIN
    "6",  // RRNAME
    "10",  // OTHER
    "13"  // BLOB
  ]

  let timestamp: Date
  let queryType: String
  let domain: String
  let client: String
  let status: String
  let reply: String?

  init(from decoder: any Decoder) throws {
    var row = try decoder.unkeyedContainer()
    let time = try row.decode(V5QueryCell.self)
    guard let decodedTimestamp = time.unixDate else {
      throw ServerError.decoding("Domain query history has an invalid Unix timestamp")
    }
    timestamp = decodedTimestamp
    queryType = try row.decode(String.self).uppercased()
    let hostname = try row.decode(String.self)
    // Query logs also contain the DNS root and names unsuitable as browser hosts.
    // Preserve them for local filtering; validate only the requested mutation target.
    let name = hostname != "." && hostname.hasSuffix(".") ? String(hostname.dropLast()) : hostname
    domain = PiholeDomain.identity(name)
    client = try row.decode(String.self)
    status = try row.decode(V5QueryCell.self).stringValue
    guard !domain.isEmpty, !queryType.isEmpty, !client.isEmpty, !status.isEmpty else {
      throw ServerError.decoding("Domain query history has an empty required field")
    }
    if !row.isAtEnd { _ = try row.decode(V5QueryCell.self) }  // DNSSEC status
    reply = row.isAtEnd ? nil : try row.decode(V5QueryCell.self).stringValue
  }

  func matches(domain identity: String, interval: DateInterval) -> Bool {
    domain == identity && timestamp >= interval.start && timestamp < interval.end
  }

  func entry(clientIP: String) -> DomainQueryEntry {
    DomainQueryEntry(
      domain: domain,
      timestamp: timestamp,
      queryType: queryType,
      clientIP: clientIP,
      handling: handling,
      status: status,
      reply: reply)
  }

  private var handling: DomainQueryHandling {
    if V5QueryStatus.ruleBlocked.contains(status) { return .ruleBlocked }
    if V5QueryStatus.upstreamBlocked.contains(status) { return .upstreamBlocked }
    if Self.answeredStatuses.contains(status) {
      // Unknown/no reply and resolver failures cannot establish permitted processing.
      guard let reply, Self.permittedReplies.contains(reply) else {
        return .inconclusive
      }
      return .permitted
    }
    return .inconclusive
  }
}

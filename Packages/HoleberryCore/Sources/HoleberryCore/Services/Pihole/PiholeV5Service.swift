import Foundation
import OSLog

// swiftlint:disable file_length

/// Pi-hole v5 API implementation using static token auth and query-string endpoints.
final class PiholeV5Service: DNSControlClient {
  // MARK: - API
  private var baseURL: URL
  private var session: any HTTPRequestable
  private let apiToken: String
  private let logger = Logger(subsystem: Logger.appSubsystem, category: "v5-service")
  private static let decoder = JSONDecoder()
  private var isMutatingDomains = false
  private var domainMutationWaiters: [CheckedContinuation<Void, Never>] = []
  /// Set true once a positive deadline has been read. A later missing timer file
  /// then means that the server deleted it.
  private var hasReadDeadline = false
  /// Safety cap on the number of rows the server returns. The real filter is the time
  /// range (`from`/`until`) and status, but we keep a large limit so v5.0–5.1 servers
  /// (which ignore those params) still bound their response.
  private static let queryLimit = 5000
  private static let queryCountSlotDuration: TimeInterval = 600

  /// Shown as the `.unsupported` reason and as the capability's unavailable reason.
  nonisolated static let blocklistRefreshUnsupportedReason = "Gravity updates via API are not supported by Pi-hole v5"
  /// What a v5 server can do; read through `ServerConfig.capabilities`, never from a live client.
  nonisolated static let capabilities = ServerCapabilities(
    blocklistRefresh: .unavailable(reason: blocklistRefreshUnsupportedReason),
    kindLabel: "v5",
    typeName: "Pi-hole v5",
    webPagePath: "/admin",
    domainUnblock: .available)

  init(
    baseURL: URL,
    session: any HTTPRequestable,
    apiToken: String
  ) {
    self.baseURL = baseURL
    self.session = session
    self.apiToken = apiToken
  }

  func close() async {
    // v5 has no session-based auth — just tear down the session
    session.invalidateAndCancel()
  }

  @discardableResult
  func verifyCredential() async throws -> Bool {
    // One request is enough: `getQueryTypes` is auth-gated on every v5 web version,
    // while `status` is ungated before v5.18 and adds no auth proof.
    let response: V5CredentialProbeResponse = try await send(
      params: ["getQueryTypes": nil], context: "Credential check")
    if response.ftlNotRunning == true { throw ServerError.server(200, "FTL not running") }
    // AdminLTE answers HTTP 200 with an `error` message when it cannot reach FTL.
    if let error = response.error { throw ServerError.server(200, error) }
    // A valid token always gets a `querytypes` key; a rejected one answers `[]`, which
    // `throwIfAuthenticationRejected` already handles. Any other reply is unexpected.
    guard response.querytypes != nil else {
      throw ServerError.unexpectedResponse("missing querytypes key")
    }
    return apiToken.isEmpty
  }

  func checkStatus() async throws -> BlockingStatus {
    let status: V5StatusResponse = try await send(
      params: ["status": nil], context: "Blocking status")
    if status.ftlNotRunning == true { throw ServerError.server(200, "FTL not running") }

    // v5.18+ answers 200 `[]` for a rejected token; `{}` still means unauthenticated.
    guard let rawStatus = status.status else { throw ServerError.unauthorized }

    if rawStatus == "enabled" {
      return .enabled
    }
    return .disabled(try await readDisableTimer())
  }

  // MARK: - Query count history

  func getQueryCountHistory() async throws -> [QueryCountSlot] {
    let response: V5OverTimeResponse = try await send(
      params: ["overTimeData10mins": nil],
      context: "Query history",
      decodingErrorPrefix: "Unexpected history format")
    return try Self.queryCountSlots(from: response)
  }

  // MARK: - Summary

  func getQuerySummary() async throws -> QuerySummary {
    let (data, httpResponse) = try await getRequest(
      path: "/admin/api.php", params: ["summaryRaw": nil]
    )

    // v5 serves the FTL stats as float values with snake_case keys.
    let response: V5SummaryResponse
    do {
      response = try decodeResponse(
        data: data, response: httpResponse, context: "Query summary")
    } catch ServerError.decoding {
      let body = String(data: data, encoding: .utf8) ?? ""
      throw ServerError.decoding("Unexpected summary format: \(body)")
    }

    guard let totalQueries = Int(exactly: response.dnsQueriesToday),
      let totalBlocked = Int(exactly: response.adsBlockedToday)
    else {
      let body = String(data: data, encoding: .utf8) ?? ""
      throw ServerError.decoding("Unexpected summary format: \(body)")
    }

    let gravityLastUpdated: Date?
    if let gravity = response.gravityLastUpdated,
      gravity.fileExists,
      let absolute = gravity.absolute
    {
      gravityLastUpdated = Date(timeIntervalSince1970: absolute)
    } else {
      gravityLastUpdated = nil
    }

    return QuerySummary(
      totalQueries: totalQueries,
      totalBlocked: totalBlocked,
      gravityLastUpdated: gravityLastUpdated
    )
  }

  func refreshBlocklists() async throws {
    // v5 has no token-authenticated gravity trigger (the web UI's internal
    // script requires a PHP session cookie). Supported automation is
    // server-side only (cron / `pihole -g`).
    throw ServerError.unsupported(Self.blocklistRefreshUnsupportedReason)
  }

  func setBlocking(enabled: Bool, duration: TimeInterval?) async throws {
    if enabled {
      let (data, httpResponse) = try await getRequest(
        path: "/admin/api.php", params: ["enable": nil]
      )
      guard httpResponse.isSuccess else {
        throw ServerError.server(httpResponse.statusCode, String(data: data, encoding: .utf8))
      }
      try throwIfAuthenticationRejected(data)
    } else {
      let seconds = duration.map { Int($0) } ?? 0
      let (data, httpResponse) = try await getRequest(
        path: "/admin/api.php", params: ["disable": String(seconds)]
      )
      guard httpResponse.isSuccess else {
        throw ServerError.server(httpResponse.statusCode, String(data: data, encoding: .utf8))
      }
      try throwIfAuthenticationRejected(data)
    }
  }

  func getRecentBlocked(forClientIp: String?, interval: DateInterval) async throws -> [BlockedDomain] {
    // Web v5 ignores `client` and `status` when `from`/`until` are set, so the
    // service filters status, time and client locally.
    var params: [String: String?] = [
      "getAllQueries": String(Self.queryLimit),
      "from": String(Int(interval.start.timeIntervalSince1970)),
      "until": String(Int(interval.end.timeIntervalSince1970)),
      "status": V5QueryStatus.ruleBlocked.sorted().joined(separator: ",")
    ]
    if let forClientIp {
      params["client"] = forClientIp
    }

    let response: V5RecentQueriesResponse = try await send(
      params: params, context: "Recent blocked queries")

    let fromTime = interval.start.timeIntervalSince1970
    let untilTime = interval.end.timeIntervalSince1970
    let inRange = response.rows.filter { row in
      V5QueryStatus.ruleBlocked.contains(row.status)
        && row.timestamp.timeIntervalSince1970 >= fromTime
        && row.timestamp.timeIntervalSince1970 <= untilTime
    }

    guard let forClientIp else { return inRange.map(blockedDomain(from:)) }

    // FTL writes either the client's hostname or its IP, so match both forms.
    let directMatches = inRange.filter { $0.client == forClientIp }
    let candidates = Set(inRange.filter { !$0.client.isIPAddress }.map { Self.clientNameIdentity($0.client) })
    guard !candidates.isEmpty else { return directMatches.map(blockedDomain(from:)) }

    let clients = try await recentBlockedClientNames()
    guard
      let resolved = Self.verifiedClientNames(
        candidates, forClientIP: forClientIp, clients: clients)
    else {
      return directMatches.map(blockedDomain(from:))
    }
    let matching = inRange.filter { row in
      row.client == forClientIp || Self.matchesVerifiedClientName(row.client, resolved: resolved)
    }
    return matching.map(blockedDomain(from:))
  }

  private func blockedDomain(from row: V5RecentQueryRow) -> BlockedDomain {
    BlockedDomain(domain: row.domain, timestamp: row.timestamp, fromClientIp: row.client)
  }

  /// `getClientNames` entries for the recent-blocked display, or none when the
  /// lookup fails; direct IP evidence still stands.
  private func recentBlockedClientNames() async throws -> [V5ClientName] {
    do {
      let response: V5ClientNamesResponse = try await send(
        params: ["getClientNames": nil], context: "Client names", decodingErrorPrefix: "Client names")
      try Task.checkCancellation()
      return response.clients
    } catch {
      if error.isTaskCancellation { throw CancellationError() }
      let description = ServerError.logDescription(for: error)
      logger.warning(
        "Recent blocked client-name lookup failed, matching by IP only: \(description, privacy: .public)"
      )
      return []
    }
  }

  func getDomainQueryHistory(
    domains: [String], forClientIP: String, interval: DateInterval
  ) async throws -> [String: DomainQueryHistory] {
    try Task.checkCancellation()
    // Validate every target before the one request so an invalid input sends nothing.
    let identities = try domains.map { try PiholeDomain.validatedIdentity($0) }
    // v5 selects either time, domain or client filtering. Use integer bounds
    // covering the captured interval, then enforce its precise limits locally.
    guard let from = Int(exactly: interval.start.timeIntervalSince1970.rounded(.down)),
      let until = Int(exactly: interval.end.timeIntervalSince1970.rounded(.up))
    else { throw ServerError.unknown("Invalid domain query history interval") }
    let historyParams: [String: String?] = ["getAllQueries": nil, "from": String(from), "until": String(until)]
    let response: V5DomainQueryHistoryResponse
    do {
      response = try await send(
        params: historyParams, context: "Domain query history", decodingErrorPrefix: "Domain query history")
    } catch {
      if error.isTaskCancellation { throw CancellationError() }
      throw error
    }
    try Task.checkCancellation()

    var rowsByDomain: [String: [V5DomainQueryRow]] = [:]
    var directMatches: [String: [V5DomainQueryRow]] = [:]
    for identity in identities {
      let rows = response.data.filter { $0.matches(domain: identity, interval: interval) }
      rowsByDomain[identity] = rows
      directMatches[identity] = rows.filter { $0.client == forClientIP }
    }
    let needsNameLookup = identities.filter { directMatches[$0]?.isEmpty == true }

    // One client-name lookup serves every domain that matched only by client name.
    let fallbackRows = needsNameLookup.flatMap { rowsByDomain[$0] ?? [] }
    let fallbackNames = Self.clientNames(in: fallbackRows)
    var clients: [V5ClientName] = []
    if !fallbackNames.isEmpty {
      do {
        let namesResponse: V5ClientNamesResponse = try await send(
          params: ["getClientNames": nil], context: "Client names", decodingErrorPrefix: "Client names")
        try Task.checkCancellation()
        clients = namesResponse.clients
      } catch {
        if error.isTaskCancellation { throw CancellationError() }
        // The lookup only resolves name-only rows; direct IP evidence still stands.
        clients = []
      }
    }

    var histories: [String: DomainQueryHistory] = [:]
    for (domain, identity) in zip(domains, identities) {
      let rows = rowsByDomain[identity] ?? []
      let matches: [V5DomainQueryRow]
      if let direct = directMatches[identity], !direct.isEmpty {
        matches = direct
      } else {
        guard
          let resolved = Self.verifiedClientNames(
            Self.clientNames(in: rows), forClientIP: forClientIP, clients: clients)
        else {
          // An unverifiable name is inconclusive for this domain only; other domains keep their evidence.
          histories[domain] = DomainQueryHistory(entries: [], isComplete: false)
          continue
        }
        matches = rows.filter { Self.matchesVerifiedClientName($0.client, resolved: resolved) }
      }
      histories[domain] = DomainQueryHistory(entries: matches.map { $0.entry(clientIP: forClientIP) }, isComplete: true)
    }
    try Task.checkCancellation()
    return histories
  }

  /// Adds an exact entry, reading the list first to skip existing entries and classifying the add response message.
  func addDomain(_ domain: String, to list: DomainListType, comment: String?) async throws -> DomainAddOutcome {
    let identity = try PiholeDomain.validatedIdentity(domain)
    await acquireDomainMutation()
    defer { releaseDomainMutation() }
    try Task.checkCancellation()

    // A duplicate add rewrites the comment, so read the list before writing.
    let entries = try await getDomains(from: list)
    if entries.contains(where: { $0.domain.caseInsensitiveCompare(identity) == .orderedSame }) {
      return .alreadyPresent
    }
    let (data, httpResponse) = try await getRequest(
      path: "/admin/api.php",
      params: ["list": listName(for: list), "add": identity],
      method: .post,
      comment: comment
    )

    let response = try validateDomainMutationResponse(data, httpResponse)
    return try response.addOutcome(for: identity)
  }

  private func acquireDomainMutation() async {
    // v5 classifies an insert using the total domainlist row count. All our
    // adds and deletes must wait so they cannot skew each other's counts.
    if isMutatingDomains {
      await withCheckedContinuation { domainMutationWaiters.append($0) }
    } else {
      isMutatingDomains = true
    }
  }

  private func releaseDomainMutation() {
    if domainMutationWaiters.isEmpty {
      isMutatingDomains = false
    } else {
      domainMutationWaiters.removeFirst().resume()
    }
  }

  func deleteDomain(_ domain: String, from list: DomainListType) async throws {
    let identity = try PiholeDomain.validatedIdentity(domain)
    await acquireDomainMutation()
    defer { releaseDomainMutation() }
    try Task.checkCancellation()
    // Deleting an entry that is already gone succeeds upstream.
    let (data, httpResponse) = try await getRequest(
      path: "/admin/api.php", params: ["list": listName(for: list), "sub": identity]
    )
    try validateDomainMutationResponse(data, httpResponse)
  }

  @discardableResult
  private func validateDomainMutationResponse(
    _ data: Data, _ httpResponse: HTTPURLResponse
  ) throws -> V5DomainMutationResponse {
    guard httpResponse.isSuccess else {
      throw ServerError.server(httpResponse.statusCode, String(data: data, encoding: .utf8))
    }
    try throwIfAuthenticationRejected(data)

    guard let response = try? Self.decoder.decode(V5DomainMutationResponse.self, from: data) else {
      throw ServerError.decoding("Domain operation: expected a success flag and optional message")
    }

    // v5 reports operation errors in JSON without changing the HTTP 200 status.
    guard response.success else {
      throw ServerError.server(httpResponse.statusCode, response.message)
    }
    return response
  }

  func getDomains(from list: DomainListType) async throws -> [DomainEntry] {
    try await fetchDomainList(listType: listName(for: list))
  }

  func getDomain(_ domain: String, from list: DomainListType) async throws -> DomainEntry? {
    // Foundation converts Unicode DNS names to their ASCII (punycode) identity.
    let identity = try PiholeDomain.validatedIdentity(domain)
    let entries = try await getDomains(from: list)
    return entries.first { $0.domain.caseInsensitiveCompare(identity) == .orderedSame }
  }

  /// v5 names the lists white/black in its admin API.
  private func listName(for list: DomainListType) -> String {
    list == .allow ? "white" : "black"
  }

  private func fetchDomainList(listType: String) async throws -> [DomainEntry] {
    // v5 returns {"data":[…]} as JSON; it has never returned HTML (verified v5.5–v5.21).
    let response: V5DomainsResponse = try await send(
      params: ["list": listType],
      context: "Domain list",
      decodingErrorPrefix: "Domain list \(listType)")
    return response.data.map { entry in
      DomainEntry(
        id: entry.id,
        domain: Self.domainIdentity(from: entry.domain),
        type: entry.type,
        comment: entry.comment,
        enabled: entry.enabled
      )
    }
  }

  /// v5 returns IDNs as HTML-escaped Unicode followed by the ASCII identity
  /// in parentheses, e.g. `b&uuml;cher.de (xn--bcher-kva.de)` (`groups.php`).
  private static func domainIdentity(from value: String) -> String {
    guard value.hasSuffix(")"), let open = value.lastIndex(of: "(") else { return value }
    let ascii = value[value.index(after: open)..<value.index(before: value.endIndex)]
    let labels = ascii.split(separator: ".")
    guard labels.contains(where: { $0.hasPrefix("xn--") }), !ascii.contains(" ") else { return value }
    return String(ascii)
  }

  private func send<Response: Decodable>(
    params: [String: String?],
    method: HTTPMethod = .get,
    comment: String? = nil,
    context: String,
    decodingErrorPrefix: String? = nil
  ) async throws -> Response {
    let (data, response) = try await getRequest(
      path: "/admin/api.php", params: params, method: method, comment: comment)
    return try decodeResponse(
      data: data, response: response, context: context, decodingErrorPrefix: decodingErrorPrefix)
  }

  /// v5 answers 200 `[]` (JSON) or `Not authorized!` (lists) when a token is rejected.
  private func throwIfAuthenticationRejected(_ data: Data) throws {
    let body = (String(data: data, encoding: .utf8) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
    if body == "[]" || body == "Not authorized!" {
      throw ServerError.unauthorized
    }
  }

  private func decodeResponse<Response: Decodable>(
    data: Data, response: HTTPURLResponse, context: String, decodingErrorPrefix: String? = nil
  ) throws -> Response {
    guard response.isSuccess else {
      throw ServerError.server(response.statusCode, String(data: data, encoding: .utf8))
    }
    try throwIfAuthenticationRejected(data)
    do {
      return try Self.decoder.decode(Response.self, from: data)
    } catch {
      logger.error(
        """
        \(context, privacy: .public) decode failed. Status \(response.statusCode). \
        Error: \(String(describing: error), privacy: .private)
        """
      )
      let prefix = decodingErrorPrefix.map { "\($0): " } ?? ""
      throw ServerError.decoding("\(prefix)\(error.localizedDescription)")
    }
  }

  private func getRequest(
    path: String, params: [String: String?], method: HTTPMethod = .get, comment: String? = nil
  ) async throws -> (
    Data, HTTPURLResponse
  ) {
    var components = URLComponents(url: baseURL.appendingPathComponent(path), resolvingAgainstBaseURL: false)
    var queryItems: [URLQueryItem] = [URLQueryItem(name: "auth", value: apiToken)]

    for (key, value) in params {
      if let value {
        queryItems.append(URLQueryItem(name: key, value: value))
      } else {
        queryItems.append(URLQueryItem(name: key, value: nil))
      }
    }

    components?.queryItems = queryItems

    guard let url = components?.url else {
      throw ServerError.unknown("Invalid URL for path: \(path)")
    }

    var request = URLRequest(url: url)
    request.httpMethod = method.rawValue
    request.timeoutInterval = 15
    if method == .post {
      // api.php forwards domain/type to groups.php, which reads the comment from $_POST.
      let allowed = CharacterSet.alphanumerics
      guard let encoded = (comment ?? "").addingPercentEncoding(withAllowedCharacters: allowed) else {
        throw ServerError.unknown("Invalid domain comment")
      }
      request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
      request.httpBody = Data("comment=\(encoded)".utf8)
    }

    let (data, response): (Data, URLResponse)
    do {
      (data, response) = try await session.data(for: request)
    } catch {
      throw ServerError.transport(error)
    }

    guard let httpResponse = response as? HTTPURLResponse else {
      throw ServerError.unknown("Invalid response for \(path)")
    }
    return (data, httpResponse)
  }
}

// MARK: - Top blocked domains

extension PiholeV5Service {
  func getTopBlockedDomains(limit: Int) async throws -> [BlockedDomainCount] {
    let response: V5TopItemsResponse = try await send(
      params: ["topItems": "\(limit)"],
      context: "Top blocked domains",
      decodingErrorPrefix: "Unexpected blocked domains format")
    if response.ftlNotRunning == true {
      throw ServerError.server(200, "FTL not running")
    }
    guard let topAds = response.topAds else {
      throw ServerError.decoding("Unexpected blocked domains format: missing top_ads key")
    }
    return BlockedDomainCount.ranked(
      topAds.map { BlockedDomainCount(domain: $0.key, count: $0.value) })
  }
}

// MARK: - Device query counts

extension PiholeV5Service {
  func getDeviceQueryCounts(limit: Int) async throws -> [DeviceQueryCount] {
    let response: V5TopClientsResponse = try await send(
      params: [
        "topClients": "\(limit)",
        "topClientsBlocked": "\(limit)"
      ],
      context: "Device counts",
      decodingErrorPrefix: "Unexpected device counts format")
    if response.ftlNotRunning == true {
      throw ServerError.server(200, "FTL not running")
    }
    guard let topSources = response.topSources else {
      throw ServerError.decoding("Unexpected device counts format: missing top_sources key")
    }
    guard let topSourcesBlocked = response.topSourcesBlocked else {
      throw ServerError.decoding("Unexpected device counts format: missing top_sources_blocked key")
    }
    return DeviceQueryCount.joined(
      total: Self.deviceTotals(from: topSources),
      blocked: Self.deviceTotals(from: topSourcesBlocked))
  }

  private static func deviceTotals(from counts: [String: Int]) -> [DeviceTotal] {
    counts.map { key, count in
      let (name, address) = Self.deviceNameAndAddress(from: key)
      return DeviceTotal(name: name, ipAddress: address, count: count)
    }
  }

  private static func deviceNameAndAddress(from key: String) -> (name: String?, address: String) {
    guard let separator = key.lastIndex(of: "|") else {
      return (nil, key)
    }
    let name = String(key[..<separator])
    let address = String(key[key.index(after: separator)...])
    return (name, address)
  }
}

// MARK: - Query count slots

extension PiholeV5Service {
  private static func queryCountSlots(from response: V5OverTimeResponse) throws -> [QueryCountSlot] {
    for key in response.adsOverTime.keys {
      _ = try timestampSeconds(from: key)
    }
    let slots = try response.domainsOverTime.map { key, total in
      let seconds = try timestampSeconds(from: key)
      return QueryCountSlot(
        timestamp: Date(timeIntervalSince1970: seconds),
        duration: Self.queryCountSlotDuration,
        totalQueries: total,
        totalBlocked: response.adsOverTime[key] ?? 0)
    }
    return slots.sorted { $0.timestamp < $1.timestamp }
  }

  private static func timestampSeconds(from key: String) throws -> Double {
    guard let seconds = Double(key), seconds.isFinite else {
      throw ServerError.decoding("Unexpected history format: timestamp key is not a number")
    }
    return seconds
  }
}

// MARK: - Client matching

extension PiholeV5Service {
  /// Client names in `rows` that are not IP addresses, in the identity form `/api.php?getClientNames` uses.
  private static func clientNames(in rows: [V5DomainQueryRow]) -> Set<String> {
    Set(rows.filter { !$0.client.isIPAddress }.map { clientNameIdentity($0.client) })
  }

  /// Returns the verified client-name identities that belong to `forClientIP`, or `nil`
  /// when the candidate names cannot be verified for that address.
  /// Empty when there are no candidate names, so no lookup is needed.
  private static func verifiedClientNames(
    _ names: Set<String>, forClientIP: String, clients: [V5ClientName]
  ) -> Set<String>? {
    guard !names.isEmpty else { return [] }
    let clientNames = Set(
      clients.filter { $0.ipAddress == forClientIP }.map { Self.clientNameIdentity($0.name) })
    guard !clientNames.isEmpty, clientNames.allSatisfy({ !$0.isEmpty && $0 != "hidden" }) else {
      return nil
    }
    let matches = names.intersection(clientNames)
    guard
      !clients.contains(where: {
        matches.contains(Self.clientNameIdentity($0.name)) && $0.ipAddress != forClientIP
      })
    else {
      return nil
    }
    return matches
  }

  /// Whether a row's client is a hostname that belongs to the requested client.
  private static func matchesVerifiedClientName(_ client: String, resolved: Set<String>) -> Bool {
    !client.isIPAddress && resolved.contains(Self.clientNameIdentity(client))
  }

  /// Normalizes a client hostname so query-log names and `getClientNames` names compare equal:
  /// drops one trailing root dot and lowercases. Example: `"MacBook.lan."` → `"macbook.lan"`.
  private static func clientNameIdentity(_ value: String) -> String {
    (value.hasSuffix(".") ? String(value.dropLast()) : value).lowercased()
  }
}

// MARK: - Disable timer

/// Reads the disable timer behind a v5 disabled status.
extension PiholeV5Service {
  /// v5 re-enables a few seconds after the deadline; inside this window report 0 rather than a stale deadline.
  nonisolated static let disableTimerExpiryGrace: TimeInterval = 15
  /// The timer file only adds detail to `?status`, so its read must not stall the poll.
  nonisolated static let disableTimerTimeout: TimeInterval = 3

  /// Reads the static timer file that `api.php?disable=N` writes. Best effort
  /// except for task cancellation, which propagates: `?status` stays the source
  /// of truth. A missing file means indefinite only after an earlier deadline
  /// proved that the server root is reachable; otherwise the timer is unknown.
  private func readDisableTimer() async throws -> DisableTimer {
    var request = URLRequest(url: baseURL.appendingPathComponent("custom_disable_timer"))
    request.httpMethod = HTTPMethod.get.rawValue
    request.timeoutInterval = Self.disableTimerTimeout
    // The deadline changes on every disable; a cached copy or its Date header would give a wrong countdown.
    request.cachePolicy = .reloadIgnoringLocalCacheData

    let data: Data
    let response: URLResponse
    do {
      (data, response) = try await session.data(for: request)
    } catch {
      if error.isTaskCancellation { throw CancellationError() }
      // A missing or unreachable file is not an error: the countdown is optional.
      logger.debug(
        "Disable timer read failed: \(String(describing: error), privacy: .private)"
      )
      return .unknown
    }

    guard let httpResponse = response as? HTTPURLResponse else {
      return .unknown
    }
    if httpResponse.statusCode == 404 {
      return missingFileTimer
    }
    guard httpResponse.isSuccess else {
      return .unknown
    }
    let body = (String(data: data, encoding: .utf8) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
    // PHP truncates the timer file before it writes it, so an empty body is a partial read.
    guard !body.isEmpty else {
      return .unknown
    }
    // Pi-hole writes integer epoch milliseconds; Int64 rejects `inf` and PHP's float overflow forms.
    guard let deadline = Int64(body) else {
      return missingFileTimer
    }
    guard deadline > 0 else {
      return .unknown
    }

    hasReadDeadline = true
    let serverNow = httpResponse.serverDate ?? Date()
    guard let remaining = Self.remainingSeconds(deadlineMilliseconds: Double(deadline), serverNow: serverNow) else {
      return .unknown
    }
    return .remaining(remaining)
  }

  /// A deadline read earlier proves that the server root is reachable, so a
  /// missing file now means that `api.php` deleted it. Web v5.17 answers with
  /// its splash page in place of a 404, so a non-integer body follows the same
  /// rule. Without that proof, the deadline could not be learned.
  private var missingFileTimer: DisableTimer {
    hasReadDeadline ? .indefinite : .unknown
  }

  /// Seconds left until a timed disable expires; `nil` means the deadline is stale.
  nonisolated static func remainingSeconds(
    deadlineMilliseconds: Double, serverNow: Date
  ) -> TimeInterval? {
    let remaining = deadlineMilliseconds / 1000 - serverNow.timeIntervalSince1970
    if remaining > 0 { return remaining }
    if remaining > -disableTimerExpiryGrace { return 0 }
    return nil
  }
}

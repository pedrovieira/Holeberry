import Foundation
import OSLog

// swiftlint:disable file_length

/// Pi-hole v6 API implementation using session-based auth (X-FTL-SID) and JSON REST endpoints.
final class PiholeV6Service: DNSControlClient {
  private static let queryCountSlotDuration: TimeInterval = 600
  /// Safety cap on the number of rows the server returns. The real filter is the time
  /// range (`from`/`until`), but a large limit prevents unbounded responses.
  private static let queryLimit = 5000
  /// Rows per history page. One page covers one domain and one client for 15 minutes.
  private static let historyPageSize = 50
  /// Upper bound on history pages per hostname. Reading stops earlier on a short page, when
  /// `recordsFiltered` is covered, or when there is no cursor; past the cap the history is incomplete.
  private static let historyMaxPages = 3

  // MARK: - API
  private var baseURL: URL
  private var urlSession: any HTTPRequestable
  private let authSession: any AuthSessionProviding
  /// Set synchronously before the first `close()` await so a second call is a no-op.
  private var isClosed = false
  private static let decoder = JSONDecoder()
  private static let encoder = JSONEncoder()
  private let logger = Logger(subsystem: Logger.appSubsystem, category: "v6-service")

  // MARK: - Capabilities

  /// What a v6 server can do; read through `ServerConfig.capabilities`, never from a live client.
  nonisolated static let capabilities = ServerCapabilities(
    blocklistRefresh: .available,
    kindLabel: "v6",
    typeName: "Pi-hole v6",
    webPagePath: "/admin",
    domainUnblock: .available
  )

  /// Creates a v6 service.
  ///
  /// `urlSession` must be the same transport `authSession` uses: the auth
  /// session releases it on `close()`.  The production factory shares one
  /// session between both.
  init(
    baseURL: URL,
    urlSession: any HTTPRequestable,
    authSession: any AuthSessionProviding
  ) {
    self.baseURL = baseURL
    self.urlSession = urlSession
    self.authSession = authSession
  }

  func close() async {
    guard !isClosed else { return }
    isClosed = true
    // The v6 auth session owns transport release, including any late-login DELETE.
    await authSession.close()
  }

  @discardableResult
  func verifyCredential() async throws -> Bool {
    _ = try await checkStatus()
    return await authSession.isPasswordless
  }

  func checkStatus() async throws -> BlockingStatus {
    let status: V6BlockingResponse = try await send(
      url: baseURL.appendingPathComponent("/api/dns/blocking"), context: "Blocking status")

    if status.blocking == "enabled" {
      return .enabled
    }
    if let timer = status.timer {
      return .disabled(.remaining(timer))
    }
    if status.blocking == "disabled" {
      return .disabled(.indefinite)
    }
    return .disabled(.unknown)
  }

  func setBlocking(enabled: Bool, duration: TimeInterval?) async throws {
    let body = V6SetBlockingBody(blocking: enabled, timer: enabled ? nil : duration)
    let (data, httpResponse) = try await authenticatedRequest(
      path: "/api/dns/blocking", method: .post, body: body
    )

    guard httpResponse.isSuccess else {
      throw ServerError.server(httpResponse.statusCode, String(data: data, encoding: .utf8))
    }
  }

  func getRecentBlocked(forClientIp: String?, interval: DateInterval) async throws -> [BlockedDomain] {
    let queriesURL = baseURL.appendingPathComponent("/api/queries")
    guard var components = URLComponents(url: queriesURL, resolvingAgainstBaseURL: false) else {
      throw ServerError.unknown("Invalid base URL")
    }
    var queryItems: [URLQueryItem] = [
      // `blocklist` is FTL's name for all blocked queries; it also returns upstream blocks.
      URLQueryItem(name: "upstream", value: "blocklist"),
      URLQueryItem(name: "length", value: String(Self.queryLimit)),
      URLQueryItem(name: "from", value: String(Int(interval.start.timeIntervalSince1970))),
      URLQueryItem(name: "until", value: String(Int(interval.end.timeIntervalSince1970)))
    ]
    if let forClientIp {
      queryItems.append(URLQueryItem(name: "client_ip", value: forClientIp))
    }
    components.queryItems = queryItems
    guard let url = components.url else {
      throw ServerError.unknown("Invalid URL for /api/queries")
    }

    let result: V6QueriesResponse = try await send(
      url: url, context: "Recent blocked queries")

    let ruleBlocked = result.queries.filter { entry in
      guard let status = entry.status else { return false }
      return V6QueryStatus.ruleBlocked.contains(status)
    }
    return ruleBlocked.map { entry in
      BlockedDomain(
        domain: entry.domain,
        timestamp: Date(timeIntervalSince1970: entry.time),
        fromClientIp: entry.client.ipAddress
      )
    }
  }

  // MARK: - Query history

  func getDomainQueryHistory(
    domains: [String], forClientIP: String, interval: DateInterval
  ) async throws -> [String: DomainQueryHistory] {
    var histories: [String: DomainQueryHistory] = [:]
    var firstError: (any Error)?
    var failures = 0
    for domain in domains {
      do {
        histories[domain] = try await domainQueryHistory(
          domain: domain, forClientIP: forClientIP, interval: interval)
      } catch is CancellationError {
        throw CancellationError()
      } catch {
        if Task.isCancelled { throw CancellationError() }
        failures += 1
        if firstError == nil { firstError = error }
        // One hostname's failure must not discard another hostname's evidence.
        histories[domain] = DomainQueryHistory(entries: [], isComplete: false)
      }
    }
    // A server-wide failure (auth, network) still surfaces instead of looking like no history.
    if failures == domains.count, let firstError { throw firstError }
    return histories
  }

  private func domainQueryHistory(
    domain: String, forClientIP: String, interval: DateInterval
  ) async throws -> DomainQueryHistory {
    let identity = try PiholeDomain.validatedIdentity(domain)
    var entries: [DomainQueryEntry] = []
    var cursor: Int?
    for page in 0..<Self.historyMaxPages {
      try Task.checkCancellation()
      let response: V6DomainQueryHistoryResponse
      do {
        let pageStart = page * Self.historyPageSize
        response = try await queryHistoryPage(
          domain: identity, clientIP: forClientIP, interval: interval, start: pageStart, cursor: cursor)
      } catch is CancellationError {
        throw CancellationError()
      } catch {
        if error.isTaskCancellation { throw CancellationError() }
        // A first-page failure still fails the hostname; a later page keeps the rows read so far.
        guard page > 0 else { throw error }
        return DomainQueryHistory(entries: entries, isComplete: false)
      }
      try Task.checkCancellation()
      entries += response.queries.compactMap { row in
        guard row.domain == identity, row.client.ipAddress == forClientIP,
          row.time >= interval.start.timeIntervalSince1970, row.time < interval.end.timeIntervalSince1970
        else { return nil }
        return row.entry
      }
      // A null cursor is the explicit privacy-hidden response, not an empty log.
      if response.cursorWasNull { return DomainQueryHistory(entries: entries, isComplete: false) }
      let isLastPage =
        response.queries.count < Self.historyPageSize
        || response.recordsFiltered.map { $0 <= (page + 1) * Self.historyPageSize } == true
      if isLastPage { return DomainQueryHistory(entries: entries, isComplete: true) }
      if page == 0 { cursor = response.cursor }
      // An older response without a cursor cannot support stable pagination.
      if cursor == nil { break }
    }
    return DomainQueryHistory(entries: entries, isComplete: false)
  }

  private func queryHistoryPage(
    domain: String, clientIP: String, interval: DateInterval, start: Int, cursor: Int?
  ) async throws -> V6DomainQueryHistoryResponse {
    let queriesURL = baseURL.appendingPathComponent("/api/queries")
    guard var components = URLComponents(url: queriesURL, resolvingAgainstBaseURL: false) else {
      throw ServerError.unknown("Invalid base URL")
    }
    components.queryItems = [
      URLQueryItem(name: "domain", value: domain),
      URLQueryItem(name: "client_ip", value: clientIP),
      URLQueryItem(name: "from", value: String(interval.start.timeIntervalSince1970)),
      URLQueryItem(name: "until", value: String(interval.end.timeIntervalSince1970)),
      URLQueryItem(name: "length", value: String(Self.historyPageSize)),
      URLQueryItem(name: "start", value: String(start))
    ]
    if let cursor { components.queryItems?.append(URLQueryItem(name: "cursor", value: String(cursor))) }
    guard let requestURL = components.url else { throw ServerError.unknown("Invalid domain history URL") }
    return try await send(
      url: requestURL,
      context: "Domain query history",
      decodingErrorPrefix: "Domain query history")
  }

  // MARK: - Query count history

  func getQueryCountHistory() async throws -> [QueryCountSlot] {
    let response: V6HistoryResponse = try await send(
      url: baseURL.appendingPathComponent("/api/history"),
      context: "Query history",
      decodingErrorPrefix: "Unexpected history format")
    let slots = response.history.map { slot in
      QueryCountSlot(
        timestamp: Date(timeIntervalSince1970: slot.timestamp),
        duration: Self.queryCountSlotDuration,
        totalQueries: slot.total,
        totalBlocked: slot.blocked)
    }
    return slots.sorted { $0.timestamp < $1.timestamp }
  }

  // MARK: - Top blocked domains

  func getTopBlockedDomains(limit: Int) async throws -> [BlockedDomainCount] {
    let topDomainsURL = baseURL.appendingPathComponent("/api/stats/top_domains")
    guard var components = URLComponents(url: topDomainsURL, resolvingAgainstBaseURL: false) else {
      throw ServerError.unknown("Invalid base URL")
    }
    components.queryItems = [
      URLQueryItem(name: "blocked", value: "true"),
      URLQueryItem(name: "count", value: String(limit))
    ]
    guard let url = components.url else {
      throw ServerError.unknown("Invalid URL for /api/stats/top_domains")
    }
    let response: V6TopDomainsResponse = try await send(
      url: url,
      context: "Top blocked domains",
      decodingErrorPrefix: "Unexpected blocked domains format")
    return BlockedDomainCount.ranked(
      response.domains.map { BlockedDomainCount(domain: $0.domain, count: $0.count) })
  }

  // MARK: - Device query counts

  func getDeviceQueryCounts(limit: Int) async throws -> [DeviceQueryCount] {
    async let totalRequest: V6TopClientsResponse = topClients(limit: limit, blocked: false)
    async let blockedRequest: V6TopClientsResponse = topClients(limit: limit, blocked: true)
    let total = try await totalRequest
    let blocked = try await blockedRequest
    let totalDevices = total.clients.map {
      DeviceTotal(name: $0.name, ipAddress: $0.ipAddress, count: $0.count)
    }
    let blockedDevices = blocked.clients.map {
      DeviceTotal(name: $0.name, ipAddress: $0.ipAddress, count: $0.count)
    }
    return DeviceQueryCount.joined(total: totalDevices, blocked: blockedDevices)
  }

  private func topClients(limit: Int, blocked: Bool) async throws -> V6TopClientsResponse {
    let topClientsURL = baseURL.appendingPathComponent("/api/stats/top_clients")
    guard var components = URLComponents(url: topClientsURL, resolvingAgainstBaseURL: false) else {
      throw ServerError.unknown("Invalid base URL")
    }
    components.queryItems = [
      URLQueryItem(name: "blocked", value: blocked ? "true" : "false"),
      URLQueryItem(name: "count", value: String(limit))
    ]
    guard let url = components.url else {
      throw ServerError.unknown("Invalid URL for /api/stats/top_clients")
    }
    return try await send(
      url: url,
      context: "Device counts",
      decodingErrorPrefix: "Unexpected device counts format")
  }

  // MARK: - Summary

  func getQuerySummary() async throws -> QuerySummary {
    let response: V6SummaryResponse = try await send(
      url: baseURL.appendingPathComponent("/api/stats/summary"),
      context: "Query summary",
      decodingErrorPrefix: "Unexpected summary format")

    return QuerySummary(
      totalQueries: response.queries.total,
      totalBlocked: response.queries.blocked,
      gravityLastUpdated: response.gravity?.lastUpdate.flatMap { $0 > 0 ? Date(timeIntervalSince1970: $0) : nil }
    )
  }

  func refreshBlocklists() async throws {
    // The response body streams `pihole -g` output and only completes when
    // the gravity process exits, so this request can legitimately run for
    // minutes. 900s covers the longest realistic run.
    let (data, httpResponse) = try await authenticatedRequest(
      path: "/api/action/gravity", method: .post, timeoutInterval: 900
    )

    guard httpResponse.isSuccess else {
      throw ServerError.server(httpResponse.statusCode, String(data: data, encoding: .utf8))
    }
  }

  /// Adds an exact entry, classifying insert outcomes from the HTTP status and JSON response.
  func addDomain(_ domain: String, to list: DomainListType, comment: String?) async throws -> DomainAddOutcome {
    let body = V6AddDomainBody(domain: try PiholeDomain.validatedIdentity(domain), comment: comment)
    let path = "/api/domains/\(listTypeName(for: list))/exact"
    let (data, httpResponse) = try await authenticatedRequest(
      path: path, method: .post, body: body
    )

    if httpResponse.statusCode == 409 {
      return .alreadyPresent
    }

    // Newer FTL versions report a failed single insert as a 400 database error.
    if httpResponse.statusCode == 400,
      let response = try? Self.decoder.decode(V6DomainAddErrorResponse.self, from: data),
      response.error.key == "database_error",
      V6DomainAddResponse.isDuplicateError(response.error.hint)
    {
      return .alreadyPresent
    }

    guard httpResponse.isSuccess else {
      throw ServerError.server(httpResponse.statusCode, String(data: data, encoding: .utf8))
    }

    let response: V6DomainAddResponse
    do {
      response = try Self.decoder.decode(V6DomainAddResponse.self, from: data)
    } catch {
      throw ServerError.decoding("Domain add: \(error.localizedDescription)")
    }

    // FTL v6.0 returns 201 even when the insert failed. Only processed.success
    // confirms that this request created the entry; domains can include an old row.
    if let failure = response.processed.errors.first {
      if V6DomainAddResponse.isDuplicateError(failure.error) {
        return .alreadyPresent
      }
      throw ServerError.server(httpResponse.statusCode, failure.error)
    }
    guard response.processed.success.count == 1 else {
      throw ServerError.decoding("Domain add did not confirm a created entry")
    }
    return .added
  }

  func deleteDomain(_ domain: String, from list: DomainListType) async throws {
    let url = try domainURL(domain, from: list)
    let (data, httpResponse) = try await authenticatedRequest(url: url, method: .delete)

    // 404 is "Item not found": the entry is already gone, which is the state the
    // caller asked for. Anything else is a real failure.
    guard httpResponse.isSuccess || httpResponse.statusCode == 404 else {
      throw ServerError.server(httpResponse.statusCode, String(data: data, encoding: .utf8))
    }
  }

  func getDomains(from list: DomainListType) async throws -> [DomainEntry] {
    // Server-side filter. `/exact` (not the read-only `/allow` and `/deny`
    // forms) lines up with v5's `?list=white|black`, which is exact-only too.
    let url = baseURL.appendingPathComponent("/api/domains/\(listTypeName(for: list))/exact")
    return try await getDomains(url: url)
  }

  func getDomain(_ domain: String, from list: DomainListType) async throws -> DomainEntry? {
    // Foundation converts Unicode DNS names to their ASCII (punycode) identity.
    let identity = try PiholeDomain.validatedIdentity(domain)
    let entries: [DomainEntry]
    do {
      entries = try await getDomains(url: domainURL(identity, from: list))
    } catch ServerError.server(let code, _) where code == 404 {
      // 404 is "Item not found": no such entry, so `nil` is the honest answer.
      // Same status `deleteDomain` treats as already done.
      return nil
    }
    return entries.first { $0.domain.caseInsensitiveCompare(identity) == .orderedSame }
  }

  private func domainURL(_ domain: String, from list: DomainListType) throws -> URL {
    let identity = try PiholeDomain.validatedIdentity(domain)
    return baseURL.appendingPathComponent("/api/domains/\(listTypeName(for: list))/exact")
      .appendingPathComponent(identity, isDirectory: false)
  }

  private func getDomains(url: URL) async throws -> [DomainEntry] {
    // V6 wraps domains in {"domains":[...]} — decode through the wrapper.
    let response: DomainsResponse = try await send(
      url: url, context: "Domain list")
    return response.domains
  }

  /// v6 names the lists allow/deny in its REST API.
  private func listTypeName(for list: DomainListType) -> String {
    list == .allow ? "allow" : "deny"
  }

  private func send<Response: Decodable>(
    url: URL,
    method: HTTPMethod = .get,
    body: (any Encodable)? = nil,
    timeoutInterval: TimeInterval = 15,
    context: String,
    decodingErrorPrefix: String? = nil
  ) async throws -> Response {
    let (data, response) = try await authenticatedRequest(
      url: url, method: method, body: body, timeoutInterval: timeoutInterval)
    guard response.isSuccess else {
      throw ServerError.server(response.statusCode, String(data: data, encoding: .utf8))
    }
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

  private func authenticatedRequest(
    path: String,
    method: HTTPMethod = .get,
    body: (any Encodable)? = nil,
    timeoutInterval: TimeInterval = 15
  ) async throws -> (Data, HTTPURLResponse) {
    let url = baseURL.appendingPathComponent(path)
    return try await authenticatedRequest(url: url, method: method, body: body, timeoutInterval: timeoutInterval)
  }

  private func authenticatedRequest(
    url: URL,
    method: HTTPMethod = .get,
    body: (any Encodable)? = nil,
    timeoutInterval: TimeInterval = 15
  ) async throws -> (Data, HTTPURLResponse) {
    let bodyData = try body.map { try Self.encoder.encode($0) }
    return try await authSession.authorizedRequest { sid in
      var request = URLRequest(url: url)
      request.httpMethod = method.rawValue
      request.timeoutInterval = timeoutInterval

      request.setValue("application/json", forHTTPHeaderField: "Content-Type")
      // No SID on password-less servers
      if !sid.isEmpty {
        request.setValue(sid, forHTTPHeaderField: "X-FTL-SID")
      }

      if let bodyData {
        request.httpBody = bodyData
      }

      let (data, response): (Data, URLResponse)
      do {
        (data, response) = try await urlSession.data(for: request)
      } catch {
        throw ServerError.transport(error)
      }

      guard let httpResponse = response as? HTTPURLResponse else {
        throw ServerError.unknown("Invalid response for \(url.absoluteString)")
      }

      return ((data, httpResponse), httpResponse)
    }
  }
}

import Defaults
import Foundation
import HoleberryCoreTestSupport
import Testing

@testable import HoleberryCore

private let v5BaseURL = URL(string: "http://192.168.1.100")!

private func v5Response(statusCode: Int = 200, url: URL? = nil) -> HTTPURLResponse? {
  let url = url ?? URL(string: "http://192.168.1.100/test")!
  return HTTPURLResponse(url: url, statusCode: statusCode, httpVersion: "HTTP/1.1", headerFields: nil)
}

@Suite("PiholeV5Service")
@MainActor
final class PiholeV5ServiceTests {
  private let mockSession = MockURLSession()

  private func makeService() -> PiholeV5Service {
    PiholeV5Service(
      baseURL: v5BaseURL,
      session: mockSession,
      apiToken: "test-token"
    )
  }

  // MARK: - checkStatus

  @Test("checkStatus returns enabled")
  func checkStatusEnabled() async throws {
    mockSession.handlers = [
      { request in
        #expect(request.url?.absoluteString.contains("status") == true)
        let response = try #require(v5Response())
        return (Data(#"{"status":"enabled"}"#.utf8), response)
      }
    ]
    let status = try await makeService().checkStatus()
    #expect(status == .enabled)
  }

  @Test("checkStatus returns disabled")
  func checkStatusDisabled() async throws {
    mockSession.handlers = [
      { _ in
        let response = try #require(v5Response())
        return (Data(#"{"status":"disabled"}"#.utf8), response)
      }
    ]
    let status = try await makeService().checkStatus()
    #expect(status == .disabled(.unknown))
  }

  @Test("checkStatus throws on server error")
  func checkStatusServerError() async throws {
    mockSession.handlers = [
      { _ in
        let response = try #require(v5Response(statusCode: 500))
        return (Data("Internal Error".utf8), response)
      }
    ]
    await #expect(throws: ServerError.server(500, "Internal Error")) {
      try await makeService().checkStatus()
    }
  }

  @Test("checkStatus maps a TLS transport failure to tlsUntrusted")
  func checkStatusTLSUntrusted() async {
    mockSession.handlers = [
      { _ in
        throw URLError(.serverCertificateUntrusted)
      }
    ]
    await #expect(throws: ServerError.tlsUntrusted) {
      try await makeService().checkStatus()
    }
  }

  @Test("checkStatus throws unauthorized when the status key is missing (unauthenticated response)")
  func checkStatusUnauthorizedWhenStatusMissing() async throws {
    // Older v5 builds answer 200 {} when the token is not accepted.
    mockSession.handlers = [
      { _ in
        let response = try #require(v5Response())
        return (Data(#"{}"#.utf8), response)
      }
    ]
    await #expect(throws: ServerError.unauthorized) {
      try await makeService().checkStatus()
    }
  }

  @Test("checkStatus reports a stopped FTL daemon as a server error")
  func checkStatusFTLNotRunning() async throws {
    mockSession.handlers = [
      { _ in
        let response = try #require(v5Response())
        return (Data(#"{"FTLnotrunning":true}"#.utf8), response)
      }
    ]
    await #expect(throws: ServerError.server(200, "FTL not running")) {
      try await makeService().checkStatus()
    }
  }

  // MARK: - Rejected tokens

  /// A rejected token returns a top-level `[]` for every JSON endpoint.
  enum AuthGatedJSONCall: String, CaseIterable, Sendable {
    case checkStatus
    case verifyCredential
    case getQuerySummary
    case getQueryCountHistory
    case getTopBlockedDomains
    case getDeviceQueryCounts
    case setBlockingEnabled
    case setBlockingDisabled
    case getRecentBlocked

    func perform(on service: PiholeV5Service) async throws {
      switch self {
      case .checkStatus:
        _ = try await service.checkStatus()
      case .verifyCredential:
        try await service.verifyCredential()
      case .getQuerySummary:
        _ = try await service.getQuerySummary()
      case .getQueryCountHistory:
        _ = try await service.getQueryCountHistory()
      case .getTopBlockedDomains:
        _ = try await service.getTopBlockedDomains(limit: 100)
      case .getDeviceQueryCounts:
        _ = try await service.getDeviceQueryCounts(limit: 1000)
      case .setBlockingEnabled:
        try await service.setBlocking(enabled: true, duration: nil)
      case .setBlockingDisabled:
        try await service.setBlocking(enabled: false, duration: 300)
      case .getRecentBlocked:
        _ = try await service.getRecentBlocked(
          forClientIp: nil,
          interval: DateInterval(start: Date().addingTimeInterval(-3600), end: Date()))
      }
    }
  }

  @Test(
    "A rejected v5 token is unauthorized for every JSON call",
    arguments: AuthGatedJSONCall.allCases
  )
  func rejectedTokenEmptyArray(_ call: AuthGatedJSONCall) async throws {
    mockSession.handlers = [
      { _ in (Data("[]".utf8), try #require(v5Response())) }
    ]
    await #expect(throws: ServerError.unauthorized) {
      try await call.perform(on: makeService())
    }
  }

  @Test("Surrounding whitespace does not hide a rejected token")
  func rejectedTokenEmptyArrayWhitespace() async throws {
    mockSession.handlers = [
      { _ in (Data(" \n[]\t".utf8), try #require(v5Response())) }
    ]
    await #expect(throws: ServerError.unauthorized) {
      try await makeService().checkStatus()
    }
  }

  @Test("getDomains reports a plain-text authorization rejection as unauthorized")
  func getDomainsRejectedToken() async throws {
    mockSession.handlers = [
      { _ in (Data("Not authorized!".utf8), try #require(v5Response())) }
    ]
    await #expect(throws: ServerError.unauthorized) {
      try await makeService().getDomains(from: .allow)
    }
  }

  @Test("addDomain reports a plain-text authorization rejection as unauthorized")
  func addDomainRejectedToken() async throws {
    mockSession.handlers = [
      { _ in (Data(#"{"data":[]}"#.utf8), try #require(v5Response())) },
      { _ in (Data("Not authorized!".utf8), try #require(v5Response())) }
    ]
    await #expect(throws: ServerError.unauthorized) {
      try await makeService().addDomain("example.com", to: .allow, comment: nil)
    }
    #expect(mockSession.requests.count == 2)
  }

  @Test("deleteDomain reports a plain-text authorization rejection as unauthorized")
  func deleteDomainRejectedToken() async throws {
    mockSession.handlers = [
      { _ in (Data("Not authorized!".utf8), try #require(v5Response())) }
    ]
    await #expect(throws: ServerError.unauthorized) {
      try await makeService().deleteDomain("example.com", from: .allow)
    }
  }

  @Test("password-less instances work with an empty api token")
  func emptyApiTokenRequests() async throws {
    let passwordlessService = PiholeV5Service(
      baseURL: v5BaseURL,
      session: mockSession,
      apiToken: ""
    )
    mockSession.handlers = [
      { request in
        #expect(request.url?.query?.contains("auth=") == true, "empty token is sent as an empty auth param")
        let response = try #require(v5Response())
        return (Data(#"{"status":"enabled"}"#.utf8), response)
      },
      { request in
        #expect(request.url?.query?.contains("getQueryTypes") == true)
        let response = try #require(v5Response())
        return (Data(#"{"querytypes":[]}"#.utf8), response)
      }
    ]
    let status = try await passwordlessService.checkStatus()
    #expect(status == .enabled)
    #expect(try await passwordlessService.verifyCredential() == true)
  }

  // MARK: - verifyCredential

  @Test("verifyCredential rejects a token on a getQueryTypes rejection without checking status")
  func verifyCredentialWrongToken() async throws {
    mockSession.handlers = [
      { request in
        #expect(request.url?.query?.contains("getQueryTypes") == true)
        return (Data("[]".utf8), try #require(v5Response()))
      }
    ]
    await #expect(throws: ServerError.unauthorized) {
      try await makeService().verifyCredential()
    }
    #expect(mockSession.requests.count == 1, "status is not requested after a rejection")
    #expect(mockSession.requests.allSatisfy { $0.url?.query?.contains("status") != true })
  }

  @Test("verifyCredential reports a reply with no known keys as an unexpected response")
  func verifyCredentialUnexpectedReply() async throws {
    mockSession.handlers = [
      { _ in (Data("{}".utf8), try #require(v5Response())) }
    ]
    await #expect(throws: ServerError.unexpectedResponse("missing querytypes key")) {
      try await makeService().verifyCredential()
    }
    #expect(mockSession.requests.count == 1)
  }

  @Test("verifyCredential reports a stopped FTL daemon as a server error")
  func verifyCredentialFTLNotRunning() async throws {
    mockSession.handlers = [
      { _ in (Data(#"{"FTLnotrunning":true}"#.utf8), try #require(v5Response())) }
    ]
    await #expect(throws: ServerError.server(200, "FTL not running")) {
      try await makeService().verifyCredential()
    }
    #expect(mockSession.requests.count == 1)
  }

  @Test("verifyCredential reports an FTL error reply as a server error")
  func verifyCredentialFTLError() async throws {
    mockSession.handlers = [
      { _ in (Data(#"{"error":"Could not send data to server"}"#.utf8), try #require(v5Response())) }
    ]
    await #expect(throws: ServerError.server(200, "Could not send data to server")) {
      try await makeService().verifyCredential()
    }
    #expect(mockSession.requests.count == 1)
  }

  @Test("verifyCredential accepts a valid token with one request")
  func verifyCredentialValidToken() async throws {
    mockSession.handlers = [
      { request in
        #expect(request.url?.query?.contains("getQueryTypes") == true)
        #expect(request.url?.query?.contains("auth=test-token") == true)
        return (Data(#"{"querytypes":{"A (IPv4)":50.0}}"#.utf8), try #require(v5Response()))
      }
    ]
    try await makeService().verifyCredential()
    #expect(mockSession.requests.count == 1)
    #expect(mockSession.requests[0].url?.query?.contains("getQueryTypes") == true)
  }

  @Test("verifyCredential accepts an empty querytypes array")
  func verifyCredentialEmptyQueryTypes() async throws {
    mockSession.handlers = [
      { _ in (Data(#"{"querytypes":[]}"#.utf8), try #require(v5Response())) }
    ]
    try await makeService().verifyCredential()
    #expect(mockSession.requests.count == 1)
  }

  // MARK: - setBlocking

  @Test("setBlocking enables")
  func setBlockingEnable() async throws {
    mockSession.handlers = [
      { request in
        #expect(request.url?.absoluteString.contains("enable") == true)
        let response = try #require(v5Response())
        return (Data("OK".utf8), response)
      }
    ]
    try await makeService().setBlocking(enabled: true, duration: nil)
  }

  @Test("setBlocking disables with duration")
  func setBlockingDisableWithDuration() async throws {
    mockSession.handlers = [
      { request in
        #expect(request.url?.absoluteString.contains("disable") == true)
        #expect(request.url?.absoluteString.contains("300") == true)
        let response = try #require(v5Response())
        return (Data("OK".utf8), response)
      }
    ]
    try await makeService().setBlocking(enabled: false, duration: 300)
  }

  // MARK: - getQuerySummary

  @Test("getQuerySummary parses v5 response")
  func getQuerySummary() async throws {
    mockSession.handlers = [
      { request in
        #expect(request.url?.absoluteString.contains("summaryRaw") == true)
        let response = try #require(v5Response())
        let data = Data(
          #"{"dns_queries_today":1500.0,"ads_blocked_today":75.0,"gravity_last_updated":{"file_exists":true,"absolute":1726223567,"relative":{"days":2,"hours":3,"minutes":4}}}"#
            .utf8)
        return (data, response)
      }
    ]
    let summary = try await makeService().getQuerySummary()
    #expect(summary.totalQueries == 1500)
    #expect(summary.totalBlocked == 75)
    #expect(summary.gravityLastUpdated == Date(timeIntervalSince1970: 1_726_223_567))
  }

  @Test("getQuerySummary returns nil gravity date when file missing")
  func getQuerySummaryGravityFileMissing() async throws {
    mockSession.handlers = [
      { _ in
        let response = try #require(v5Response())
        let data = Data(
          #"{"dns_queries_today":1500.0,"ads_blocked_today":75.0,"gravity_last_updated":{"file_exists":false}}"#.utf8)
        return (data, response)
      }
    ]
    let summary = try await makeService().getQuerySummary()
    #expect(summary.gravityLastUpdated == nil)
  }

  @Test("getQuerySummary throws on missing keys")
  func getQuerySummaryMissingKeys() async throws {
    mockSession.handlers = [
      { _ in
        let response = try #require(v5Response())
        let data = Data(#"{"other":"data"}"#.utf8)
        return (data, response)
      }
    ]
    await #expect(throws: ServerError.decoding("Unexpected summary format: {\"other\":\"data\"}")) {
      try await makeService().getQuerySummary()
    }
  }

  // MARK: - getQueryCountHistory

  @Test("getQueryCountHistory parses and sorts v5 slots")
  func getQueryCountHistory() async throws {
    mockSession.handlers = [
      { request in
        #expect(request.url?.path == "/admin/api.php")
        #expect(request.url?.absoluteString.contains("overTimeData10mins") == true)
        let response = try #require(v5Response())
        let data = Data(
          #"{"domains_over_time":{"1704069300":25,"1704070500":45,"1704067500":10,"1704069900":35,"1704068100":30,"1704068700":15},"ads_over_time":{"1704068100":5,"1704070500":9,"1704067500":2,"1704069300":7,"1704068700":4}}"#
            .utf8)
        return (data, response)
      }
    ]
    let slots = try await makeService().getQueryCountHistory()
    #expect(
      slots == [
        QueryCountSlot(
          timestamp: Date(timeIntervalSince1970: 1_704_067_500), duration: 600, totalQueries: 10, totalBlocked: 2),
        QueryCountSlot(
          timestamp: Date(timeIntervalSince1970: 1_704_068_100), duration: 600, totalQueries: 30, totalBlocked: 5),
        QueryCountSlot(
          timestamp: Date(timeIntervalSince1970: 1_704_068_700), duration: 600, totalQueries: 15, totalBlocked: 4),
        QueryCountSlot(
          timestamp: Date(timeIntervalSince1970: 1_704_069_300), duration: 600, totalQueries: 25, totalBlocked: 7),
        QueryCountSlot(
          timestamp: Date(timeIntervalSince1970: 1_704_069_900), duration: 600, totalQueries: 35, totalBlocked: 0),
        QueryCountSlot(
          timestamp: Date(timeIntervalSince1970: 1_704_070_500), duration: 600, totalQueries: 45, totalBlocked: 9)
      ])
  }

  @Test("getQueryCountHistory returns empty slots for empty v5 maps")
  func getQueryCountHistoryEmpty() async throws {
    mockSession.handlers = [
      { _ in
        let response = try #require(v5Response())
        return (Data(#"{"domains_over_time":[],"ads_over_time":[]}"#.utf8), response)
      }
    ]
    let slots = try await makeService().getQueryCountHistory()
    #expect(slots.isEmpty)
  }

  @Test("getQueryCountHistory throws decoding on unexpected v5 shapes")
  func getQueryCountHistoryUnexpected() async throws {
    let bodies = [
      "{}",
      #"{"domains_over_time":{"not-a-number":10},"ads_over_time":{}}"#,
      #"{"domains_over_time":{"1704067500":10},"ads_over_time":{"not-a-number":5}}"#,
      #"{"domains_over_time":[1],"ads_over_time":[]}"#
    ]
    for body in bodies {
      mockSession.handlers = [
        { _ in
          let response = try #require(v5Response())
          return (Data(body.utf8), response)
        }
      ]
      await #expect {
        try await makeService().getQueryCountHistory()
      } throws: { error in
        guard case ServerError.decoding(let message) = error else {
          Issue.record("Expected decoding error, got \(error)")
          return false
        }
        return message.hasPrefix("Unexpected history format: ")
          && !message.contains("domains_over_time")
      }
    }
  }

  // MARK: - getTopBlockedDomains

  @Test("getTopBlockedDomains requests top items from v5")
  func getTopBlockedDomainsRequest() async throws {
    mockSession.handlers = [
      { request in
        #expect(request.url?.path == "/admin/api.php")
        #expect(request.url?.query?.contains("topItems=100") == true)
        #expect(request.url?.query?.contains("auth=test-token") == true)
        let response = try #require(v5Response())
        return (Data(#"{"top_ads":{}}"#.utf8), response)
      }
    ]
    _ = try await makeService().getTopBlockedDomains(limit: 100)
  }

  @Test("getTopBlockedDomains reads top_ads and ignores top_queries")
  func getTopBlockedDomainsReadsTopAds() async throws {
    mockSession.handlers = [
      { _ in
        let response = try #require(v5Response())
        let data = Data(
          #"{"top_queries":{"ok.example.com":70},"top_ads":{"b.example.com":5,"a.example.com":5,"c.example.com":9}}"#
            .utf8)
        return (data, response)
      }
    ]
    let domains = try await makeService().getTopBlockedDomains(limit: 100)
    #expect(domains.map(\.domain) == ["c.example.com", "a.example.com", "b.example.com"])
    #expect(domains.map(\.count) == [9, 5, 5])
    #expect(!domains.map(\.domain).contains("ok.example.com"))
  }

  @Test(
    "getTopBlockedDomains returns empty for empty v5 top ads",
    arguments: [
      #"{"top_queries":[],"top_ads":[]}"#,
      #"{"top_queries":{},"top_ads":{}}"#
    ]
  )
  func getTopBlockedDomainsEmpty(body: String) async throws {
    mockSession.handlers = [
      { _ in
        let response = try #require(v5Response())
        return (Data(body.utf8), response)
      }
    ]
    let domains = try await makeService().getTopBlockedDomains(limit: 100)
    #expect(domains.isEmpty)
  }

  @Test("getTopBlockedDomains reports a stopped FTL daemon as a server error")
  func getTopBlockedDomainsFTLNotRunning() async throws {
    mockSession.handlers = [
      { _ in
        let response = try #require(v5Response())
        return (Data(#"{"FTLnotrunning":true}"#.utf8), response)
      }
    ]
    await #expect(throws: ServerError.server(200, "FTL not running")) {
      try await makeService().getTopBlockedDomains(limit: 100)
    }
  }

  @Test(
    "getTopBlockedDomains throws decoding on malformed v5 responses",
    arguments: [
      #"{"top_queries":{}}"#,
      #"{"top_ads":[3,1]}"#,
      "{}"
    ]
  )
  func getTopBlockedDomainsMalformed(body: String) async throws {
    mockSession.handlers = [
      { _ in
        let response = try #require(v5Response())
        return (Data(body.utf8), response)
      }
    ]
    await #expect {
      try await makeService().getTopBlockedDomains(limit: 100)
    } throws: { error in
      guard case ServerError.decoding = error else {
        Issue.record("Expected decoding error, got \(error)")
        return false
      }
      return true
    }
  }

  // MARK: - getDeviceQueryCounts

  @Test("getDeviceQueryCounts reads names and IPs from the keys")
  func getDeviceQueryCountsReadsNamesAndIPs() async throws {
    let expected = [
      DeviceQueryCount(name: "LGwebOSTV.lan", ipAddress: "192.168.1.40", totalQueries: 100, totalBlocked: 40),
      DeviceQueryCount(name: nil, ipAddress: "192.168.1.9", totalQueries: 7, totalBlocked: 0)
    ]
    mockSession.handlers = [
      { request in
        #expect(request.url?.path == "/admin/api.php")
        #expect(request.url?.query?.contains("topClients=1000") == true)
        #expect(request.url?.query?.contains("topClientsBlocked=1000") == true)
        #expect(request.url?.query?.contains("auth=test-token") == true)
        let response = try #require(v5Response())
        let data = Data(
          #"{"top_sources":{"LGwebOSTV.lan|192.168.1.40":100,"192.168.1.9":7},"top_sources_blocked":{"LGwebOSTV.lan|192.168.1.40":40}}"#
            .utf8)
        return (data, response)
      }
    ]

    let devices = try await makeService().getDeviceQueryCounts(limit: 1000)

    #expect(devices == expected)
    #expect(mockSession.requests.count == 1)
  }

  @Test("A device name with a pipe keeps the correct IP")
  func getDeviceQueryCountsPipeInName() async throws {
    mockSession.handlers = [
      { _ in
        let response = try #require(v5Response())
        let data = Data(
          #"{"top_sources":{"a|b|10.0.0.2":5},"top_sources_blocked":{"a|b|10.0.0.2":2}}"#.utf8)
        return (data, response)
      }
    ]

    let devices = try await makeService().getDeviceQueryCounts(limit: 1000)

    #expect(
      devices == [DeviceQueryCount(name: "a|b", ipAddress: "10.0.0.2", totalQueries: 5, totalBlocked: 2)]
    )
  }

  @Test("Empty device arrays give an empty list")
  func getDeviceQueryCountsEmpty() async throws {
    mockSession.handlers = [
      { _ in
        let response = try #require(v5Response())
        return (Data(#"{"top_sources":[],"top_sources_blocked":[]}"#.utf8), response)
      }
    ]

    let devices = try await makeService().getDeviceQueryCounts(limit: 1000)

    #expect(devices.isEmpty)
  }

  @Test(
    "A reply without top_sources or top_sources_blocked is a decoding error",
    arguments: [
      #"{"top_sources_blocked":{}}"#,
      #"{"top_sources":{}}"#
    ]
  )
  func getDeviceQueryCountsMissingMap(body: String) async throws {
    mockSession.handlers = [
      { _ in
        let response = try #require(v5Response())
        return (Data(body.utf8), response)
      }
    ]

    await #expect {
      try await makeService().getDeviceQueryCounts(limit: 1000)
    } throws: { error in
      guard case ServerError.decoding = error else {
        Issue.record("Expected decoding error, got \(error)")
        return false
      }
      return true
    }
  }

  @Test("Device counts with FTL not running are a server error")
  func getDeviceQueryCountsFTLNotRunning() async throws {
    mockSession.handlers = [
      { _ in
        let response = try #require(v5Response())
        return (Data(#"{"FTLnotrunning":true}"#.utf8), response)
      }
    ]

    await #expect(throws: ServerError.server(200, "FTL not running")) {
      try await makeService().getDeviceQueryCounts(limit: 1000)
    }
  }

  @Test("Device counts with a rejected token are unauthorized")
  func getDeviceQueryCountsUnauthorized() async throws {
    mockSession.handlers = [
      { _ in (Data("[]".utf8), try #require(v5Response())) }
    ]

    await #expect(throws: ServerError.unauthorized) {
      try await makeService().getDeviceQueryCounts(limit: 1000)
    }
  }

  // MARK: - refreshBlocklists

  @Test("refreshBlocklists is unsupported on v5")
  func refreshBlocklistsUnsupported() async {
    await #expect(throws: ServerError.unsupported("Gravity updates via API are not supported by Pi-hole v5")) {
      try await makeService().refreshBlocklists()
    }
  }

  // MARK: - getRecentBlocked

  @Test("getRecentBlocked filters blocked queries")
  func getRecentBlocked() async throws {
    let now = Date()
    let interval = DateInterval(start: now.addingTimeInterval(-3600), end: now)
    let timestamp1 = Int(now.addingTimeInterval(-1800).timeIntervalSince1970)
    let timestamp2 = Int(now.addingTimeInterval(-900).timeIntervalSince1970)
    let timestamp3 = Int(now.addingTimeInterval(-300).timeIntervalSince1970)

    mockSession.handlers = [
      { request in
        let urlStr = request.url?.absoluteString ?? ""
        #expect(urlStr.contains("getAllQueries"))
        let from = Int(now.addingTimeInterval(-3600).timeIntervalSince1970)
        let until = Int(now.timeIntervalSince1970)
        #expect(urlStr.contains("from=\(from)") || urlStr.contains("until=\(until)"))
        let response = try #require(v5Response())
        let json =
          "{\"data\":[[\"\(timestamp1)\",\"A\",\"blocked.com\",\"192.168.1.5\"," + "\"1\",\"Blocked\",\"0\"],"
          + "[\"\(timestamp2)\",\"A\",\"allowed.com\",\"192.168.1.5\"," + "\"2\",\"OK\",\"0\"],"
          + "[\"\(timestamp3)\",\"A\",\"tracker.net\",\"192.168.1.10\"," + "\"1\",\"Blocked\",\"0\"]]}"
        return (Data(json.utf8), response)
      }
    ]
    let blocked = try await makeService().getRecentBlocked(forClientIp: nil, interval: interval)
    #expect(blocked.count == 2)
    #expect(blocked[0].domain == "blocked.com")
    #expect(blocked[0].timestamp == Date(timeIntervalSince1970: TimeInterval(timestamp1)))
    #expect(blocked[1].domain == "tracker.net")
  }

  @Test("getRecentBlocked lists only blocks from Pi-hole rules", arguments: 0...18)
  func recentBlockedStatus(_ status: Int) async throws {
    let now = Date()
    let interval = DateInterval(start: now.addingTimeInterval(-3600), end: now)
    let timestamp = Int(now.addingTimeInterval(-600).timeIntervalSince1970)

    mockSession.handlers = [
      { _ in
        let response = try #require(v5Response())
        let json =
          "{\"data\":[[\"\(timestamp)\",\"A\",\"example.com\",\"192.168.1.5\"," + "\"\(status)\",\"Blocked\",\"0\"]]}"
        return (Data(json.utf8), response)
      }
    ]
    let blocked = try await makeService().getRecentBlocked(forClientIp: nil, interval: interval)
    #expect(blocked.map(\.domain) == ([1, 4, 5, 9, 10, 11].contains(status) ? ["example.com"] : []))
  }

  @Test("getRecentBlocked reads a numeric status")
  func recentBlockedNumericStatus() async throws {
    let now = Date()
    let interval = DateInterval(start: now.addingTimeInterval(-3600), end: now)
    let timestamp = Int(now.addingTimeInterval(-600).timeIntervalSince1970)

    mockSession.handlers = [
      { _ in
        let response = try #require(v5Response())
        let json =
          "{\"data\":[[\"\(timestamp)\",\"A\",\"example.com\",\"192.168.1.5\"," + "9,\"Blocked\",\"0\"]]}"
        return (Data(json.utf8), response)
      }
    ]
    let blocked = try await makeService().getRecentBlocked(forClientIp: nil, interval: interval)
    #expect(blocked.map(\.domain) == ["example.com"])
  }

  @Test("getRecentBlocked drops the upstream block of a domain that a rule also blocks")
  func recentBlockedMixedStatuses() async throws {
    let now = Date()
    let interval = DateInterval(start: now.addingTimeInterval(-3600), end: now)
    let upstreamTimestamp = Int(now.addingTimeInterval(-1800).timeIntervalSince1970)
    let ruleBlockedTimestamp = Int(now.addingTimeInterval(-600).timeIntervalSince1970)
    let ruleBlockedTime = Date(timeIntervalSince1970: TimeInterval(ruleBlockedTimestamp))

    mockSession.handlers = [
      { _ in
        let response = try #require(v5Response())
        let json =
          "{\"data\":[[\"\(upstreamTimestamp)\",\"A\",\"example.com\",\"192.168.1.5\"," + "\"6\",\"Blocked\",\"0\"],"
          + "[\"\(ruleBlockedTimestamp)\",\"A\",\"example.com\",\"192.168.1.5\",\"5\",\"Blocked\",\"0\"]]}"
        return (Data(json.utf8), response)
      }
    ]
    let blocked = try await makeService().getRecentBlocked(forClientIp: nil, interval: interval)
    #expect(blocked.count == 1)
    #expect(blocked.first?.timestamp == ruleBlockedTime)
  }

  @Test("getRecentBlocked drops rows with a non-Unix timestamp")
  func getRecentBlockedDropsNonUnixTimestamp() async throws {
    let now = Date()
    let interval = DateInterval(start: now.addingTimeInterval(-3600), end: now)
    let timestamp = Int(now.addingTimeInterval(-1800).timeIntervalSince1970)
    let formatter = DateFormatter()
    formatter.locale = Locale(identifier: "en_US_POSIX")
    formatter.timeZone = TimeZone.current
    formatter.dateFormat = "yyyy-MM-dd HH:mm:ss"
    let dateString = formatter.string(from: now.addingTimeInterval(-1800))

    mockSession.handlers = [
      { _ in
        let response = try #require(v5Response())
        // The date-string row is inside the window, so only the timestamp parse can drop it.
        let json =
          "{\"data\":[[\"\(dateString)\",\"A\",\"stale.com\",\"192.168.1.5\"," + "\"1\",\"Blocked\",\"0\"],"
          + "[\"\(timestamp)\",\"A\",\"blocked.com\",\"192.168.1.5\"," + "\"1\",\"Blocked\",\"0\"]]}"
        return (Data(json.utf8), response)
      }
    ]
    let blocked = try await makeService().getRecentBlocked(forClientIp: nil, interval: interval)
    #expect(blocked.map(\.domain) == ["blocked.com"])
  }

  @Test("getRecentBlocked drops Unix rows outside the interval")
  func getRecentBlockedDropsUnixRowsOutsideInterval() async throws {
    let now = Date(timeIntervalSince1970: floor(Date().timeIntervalSince1970))
    let interval = DateInterval(start: now.addingTimeInterval(-3600), end: now)
    let startSecs = Int(interval.start.timeIntervalSince1970)
    let endSecs = Int(now.timeIntervalSince1970)
    let beforeStartSecs = startSecs - 1
    let afterEndSecs = endSecs + 1

    mockSession.handlers = [
      { _ in
        let response = try #require(v5Response())
        let json =
          "{\"data\":[[\"\(beforeStartSecs)\",\"A\",\"before-start.com\",\"192.168.1.5\","
          + "\"1\",\"Blocked\",\"0\"],"
          + "[\"\(startSecs)\",\"A\",\"at-start.com\",\"192.168.1.5\"," + "\"1\",\"Blocked\",\"0\"],"
          + "[\"\(endSecs)\",\"A\",\"at-end.com\",\"192.168.1.5\"," + "\"1\",\"Blocked\",\"0\"],"
          + "[\"\(afterEndSecs)\",\"A\",\"after-end.com\",\"192.168.1.5\","
          + "\"1\",\"Blocked\",\"0\"]]}"
        return (Data(json.utf8), response)
      }
    ]
    let blocked = try await makeService().getRecentBlocked(forClientIp: nil, interval: interval)
    #expect(blocked.map(\.domain) == ["at-start.com", "at-end.com"])
  }

  @Test("getRecentBlocked reads a numeric Unix timestamp")
  func getRecentBlockedNumericTimestamp() async throws {
    let now = Date()
    let interval = DateInterval(start: now.addingTimeInterval(-3600), end: now)
    let timestamp = Int(now.addingTimeInterval(-1800).timeIntervalSince1970)

    mockSession.handlers = [
      { _ in
        let response = try #require(v5Response())
        let json = "{\"data\":[[\(timestamp),\"A\",\"blocked.com\",\"192.168.1.5\",\"1\",\"Blocked\",\"0\"]]}"
        return (Data(json.utf8), response)
      }
    ]
    let blocked = try await makeService().getRecentBlocked(forClientIp: nil, interval: interval)
    #expect(blocked.count == 1)
    #expect(blocked.first?.timestamp == Date(timeIntervalSince1970: TimeInterval(timestamp)))
  }

  // MARK: - addDomain / deleteDomain

  @Test("addDomain leaves a pre-existing entry alone")
  func addDomainHit() async throws {
    mockSession.handlers = [
      { request in
        #expect(request.url?.absoluteString.contains("list=white") == true)
        let response = try #require(v5Response())
        let json = #"{"data":[{"id":1,"domain":"example.com","type":0,"enabled":1,"comment":null,"groups":[0]}]}"#
        return (Data(json.utf8), response)
      }
    ]
    let outcome = try await makeService().addDomain(
      "Example.COM", to: .allow, comment: "uuid"
    )
    #expect(outcome == .alreadyPresent)
    #expect(mockSession.requests.count == 1, "Nothing is added, so the list read is the only request")
  }

  @Test(
    "addDomain matches an international entry by its punycode identity",
    arguments: ["xn--bcher-kva.de", "shop.xn--bcher-kva.de", "example.xn--p1ai"]
  )
  func addDomainMatchesIDN(domain: String) async throws {
    mockSession.handlers = [
      { _ in
        let displayDomain = "international.example (\(domain))"
        let json = """
          {"data":[{"id":1,"domain":"\(displayDomain)","type":0,"enabled":1,"comment":null,"groups":[0]}]}
          """
        return (Data(json.utf8), try #require(v5Response()))
      }
    ]
    let outcome = try await makeService().addDomain(
      domain, to: .allow, comment: "uuid"
    )
    #expect(outcome == .alreadyPresent)
    #expect(mockSession.requests.count == 1)
  }

  @Test("addDomain adds an entry that is not there")
  func addDomainMiss() async throws {
    mockSession.handlers = [
      { _ in (Data(#"{"data":[]}"#.utf8), try #require(v5Response())) },
      { request in
        #expect(request.url?.absoluteString.contains("list=white") == true)
        #expect(request.url?.absoluteString.contains("add=example.com") == true)
        return (Data(#"{"success":true,"message":"Added example.com"}"#.utf8), try #require(v5Response()))
      }
    ]
    let outcome = try await makeService().addDomain(
      "example.com", to: .allow, comment: "uuid"
    )
    #expect(outcome == .added)
    #expect(mockSession.requests.count == 2, "The list read is followed by the add")
  }

  @Test("deleteDomain targets the allow list")
  func deleteDomainTargetsAllowList() async throws {
    mockSession.handlers = [
      { request in
        #expect(request.url?.absoluteString.contains("list=white") == true)
        #expect(request.url?.absoluteString.contains("list=black") == false)
        #expect(request.url?.absoluteString.contains("sub=example.com") == true)
        let response = try #require(v5Response())
        return (Data(#"{"success":true}"#.utf8), response)
      }
    ]
    try await makeService().deleteDomain("example.com", from: .allow)
  }

  @Test("deleteDomain targets the deny list")
  func deleteDomainTargetsDenyList() async throws {
    mockSession.handlers = [
      { request in
        #expect(request.url?.absoluteString.contains("list=black") == true)
        #expect(request.url?.absoluteString.contains("sub=ads.example") == true)
        let response = try #require(v5Response())
        return (Data(#"{"success":true}"#.utf8), response)
      }
    ]
    try await makeService().deleteDomain("ads.example", from: .deny)
  }

  @Test("Domain writes reject HTTP 200 operation failures", arguments: [true, false])
  func domainMutationRejected(adding: Bool) async throws {
    // JSON_error adds an action object under the numeric key "0".
    let body = #"{"success":false,"message":"database is locked","0":{"action":"add_domain"}}"#
    if adding {
      mockSession.handlers.append { _ in
        (Data(#"{"data":[]}"#.utf8), try #require(v5Response()))
      }
    }
    mockSession.handlers.append { _ in (Data(body.utf8), try #require(v5Response())) }

    await #expect(throws: ServerError.server(200, "database is locked")) {
      if adding {
        _ = try await makeService().addDomain("example.com", to: .allow, comment: nil)
      } else {
        try await makeService().deleteDomain("example.com", from: .allow)
      }
    }
  }

  @Test("Domain writes reject failure replies without a message", arguments: [true, false])
  func domainMutationRejectedWithoutMessage(adding: Bool) async throws {
    if adding {
      mockSession.handlers.append { _ in
        (Data(#"{"data":[]}"#.utf8), try #require(v5Response()))
      }
    }
    mockSession.handlers.append { _ in
      (Data(#"{"success":false,"message":null}"#.utf8), try #require(v5Response()))
    }

    await #expect(throws: ServerError.server(200, nil)) {
      if adding {
        _ = try await makeService().addDomain("example.com", to: .allow, comment: nil)
      } else {
        try await makeService().deleteDomain("example.com", from: .allow)
      }
    }
  }

  @Test(
    "Domain writes reject malformed or unconfirmed replies",
    arguments: [true, false],
    ["", "{}", #"{"success":null}"#, #"{"success":"true"}"#]
  )
  func domainMutationMalformed(adding: Bool, body: String) async throws {
    if adding {
      mockSession.handlers.append { _ in
        (Data(#"{"data":[]}"#.utf8), try #require(v5Response()))
      }
    }
    mockSession.handlers.append { _ in (Data(body.utf8), try #require(v5Response())) }

    await #expect {
      if adding {
        _ = try await makeService().addDomain("example.com", to: .allow, comment: nil)
      } else {
        try await makeService().deleteDomain("example.com", from: .allow)
      }
    } throws: { error in
      guard case ServerError.decoding = error else { return false }
      return true
    }
  }

  @Test("A rejected v5 add does not create a temporary-unblock record")
  func rejectedAddIsNotTracked() async throws {
    mockSession.handlers = [
      { _ in (Data(#"{"data":[]}"#.utf8), try #require(v5Response())) },
      { _ in
        (Data(#"{"success":false,"message":"database is locked"}"#.utf8), try #require(v5Response()))
      }
    ]
    let service = makeService()
    let serverID = UUID()
    let suite = TestDefaults.makeSuite()
    let connection = ServerConnection(client: service)
    let coordinator = DomainUnblockCoordinator(
      serverID: serverID,
      connection: connection,
      store: makeTestTempUnblockStore(suite: suite),
      policy: ConcreteDomainUnblockPolicyFactory().makePolicy(for: .pihole(.v5)),
      sleep: { _ in })
    coordinator.start()

    await #expect(throws: ServerError.server(200, "database is locked")) {
      try await coordinator.unblockDomain("example.com", duration: 60)
    }
    #expect(Defaults[.tempUnblocks(for: serverID, suite: suite)].isEmpty)
    #expect(mockSession.requests.count == 3, "An add error triggers one ownership lookup")
  }

  @Test("A rejected v5 expiry delete keeps its record and retries")
  func rejectedExpiryDeletionRetries() async throws {
    mockSession.handlers = [
      { _ in (Data(#"{"data":[]}"#.utf8), try #require(v5Response())) },
      { _ in (Data(#"{"success":true,"message":"Added example.com"}"#.utf8), try #require(v5Response())) },
      { _ in
        (Data(#"{"data":[{"id":1,"domain":"example.com","type":0,"enabled":1}]}"#.utf8), try #require(v5Response()))
      },
      { _ in
        (Data(#"{"success":false,"message":"database is locked"}"#.utf8), try #require(v5Response()))
      },
      { _ in
        (Data(#"{"data":[{"id":1,"domain":"example.com","type":0,"enabled":1}]}"#.utf8), try #require(v5Response()))
      },
      { _ in (Data(#"{"success":true,"message":null}"#.utf8), try #require(v5Response())) }
    ]
    let service = makeService()
    let serverID = UUID()
    let suite = TestDefaults.makeSuite()
    var releaseRetry = false
    let connection = ServerConnection(client: service)
    let coordinator = DomainUnblockCoordinator(
      serverID: serverID,
      connection: connection,
      store: makeTestTempUnblockStore(suite: suite),
      policy: ConcreteDomainUnblockPolicyFactory().makePolicy(for: .pihole(.v5)),
      sleep: { duration in
        if duration < 10 { return }
        await waitUntil { releaseRetry }
      })
    coordinator.start()
    try await coordinator.unblockDomain("example.com", duration: 1)

    let key = Defaults.Keys.tempUnblocks(for: serverID, suite: suite)
    await waitUntil { Defaults[key].first?.pendingRemoval == true }
    #expect(Defaults[key].count == 1)
    #expect(Defaults[key].first?.retryCount == 1)
    #expect(mockSession.requests.count == 4)

    releaseRetry = true
    await waitUntil { Defaults[key].isEmpty }
    #expect(mockSession.requests.count == 6)
  }

  @Test("getDomains(from:) reads the matching list")
  func getDomainsFromList() async throws {
    mockSession.handlers = [
      { request in
        #expect(request.url?.absoluteString.contains("list=white") == true)
        let response = try #require(v5Response())
        let json = #"{"data":[{"id":1,"domain":"example.com","type":0,"enabled":1,"comment":null,"groups":[0]}]}"#
        return (Data(json.utf8), response)
      },
      { request in
        #expect(request.url?.absoluteString.contains("list=black") == true)
        let response = try #require(v5Response())
        let json = #"{"data":[{"id":2,"domain":"ads.example","type":1,"enabled":1,"comment":"manual","groups":[0]}]}"#
        return (Data(json.utf8), response)
      }
    ]
    let allow = try await makeService().getDomains(from: .allow)
    #expect(allow.map(\.domain) == ["example.com"])
    #expect(allow[0].enabled == true)
    let deny = try await makeService().getDomains(from: .deny)
    #expect(deny.map(\.domain) == ["ads.example"])
    #expect(deny[0].comment == "manual")
  }

  @Test("getDomains(from:) reduces an international entry to its punycode identity")
  func getDomainsNormalizesIDN() async throws {
    mockSession.handlers = [
      { request in
        #expect(request.url?.absoluteString.contains("list=white") == true)
        let response = try #require(v5Response())
        // web v5.21 formats an international entry as the unicode form,
        // HTML-escaped, with the ASCII name in parentheses (groups.php).
        let json = #"""
          {"data":[{"id":1,"domain":"b&uuml;cher.de (xn--bcher-kva.de)","type":0,"enabled":1,"comment":null,"groups":[0]}]}
          """#
        return (Data(json.utf8), response)
      }
    ]
    let allow = try await makeService().getDomains(from: .allow)
    #expect(allow.map(\.domain) == ["xn--bcher-kva.de"])
  }

  @Test("getDomains(from:) throws when a list fetch fails")
  func getDomainsThrowsOnFetchFailure() async throws {
    mockSession.handlers = [
      { _ in
        let response = try #require(v5Response(statusCode: 500))
        return (Data("Error".utf8), response)
      }
    ]
    await #expect(throws: ServerError.server(500, "Error")) {
      try await makeService().getDomains(from: .allow)
    }
  }

  @Test("getDomains(from:) throws a decoding error on a malformed body")
  func getDomainsThrowsOnMalformedBody() async throws {
    mockSession.handlers = [
      { _ in
        let response = try #require(v5Response())
        return (Data([0xFF, 0xFE, 0x80, 0x81]), response)
      }
    ]
    await #expect {
      try await makeService().getDomains(from: .deny)
    } throws: { error in
      guard case ServerError.decoding(let message) = error else {
        Issue.record("Expected decoding error, got \(error)")
        return false
      }
      return message.hasPrefix("Domain list black: ")
    }
  }

  // MARK: - Auth lifecycle

  @Test("close invalidates the session")
  func close() async {
    await makeService().close()
    #expect(mockSession.invalidateAndCancelCallCount == 1)
  }

  // MARK: - Allowlist routing

  @Test("addDomain routes to the allow list")
  func addDomainAllowlistRouting() async throws {
    mockSession.handlers = [
      { _ in (Data(#"{"data":[]}"#.utf8), try #require(v5Response())) },
      { request in
        #expect(request.url?.absoluteString.contains("list=white") == true)
        #expect(request.url?.absoluteString.contains("add=example.com") == true)
        let response = try #require(v5Response())
        return (Data(#"{"success":true,"message":"Added example.com"}"#.utf8), response)
      }
    ]
    #expect(try await makeService().addDomain("example.com", to: .allow, comment: nil) == .added)
  }

  // MARK: - Error branches

  @Test("checkStatus throws on decode failure")
  func checkStatusDecodeFailure() async throws {
    mockSession.handlers = [
      { _ in
        let response = try #require(v5Response())
        return (Data("not json".utf8), response)
      }
    ]
    await #expect {
      try await makeService().checkStatus()
    } throws: { error in
      guard case ServerError.decoding = error else {
        Issue.record("Expected decoding error, got \(error)")
        return false
      }
      return true
    }
  }

  @Test("getQuerySummary throws on server error")
  func getQuerySummaryServerError() async throws {
    mockSession.handlers = [
      { _ in
        let response = try #require(v5Response(statusCode: 500))
        return (Data("Error".utf8), response)
      }
    ]
    await #expect(throws: ServerError.server(500, "Error")) {
      try await makeService().getQuerySummary()
    }
  }

  @Test("setBlocking throws on server error")
  func setBlockingServerError() async throws {
    mockSession.handlers = [
      { _ in
        let response = try #require(v5Response(statusCode: 500))
        return (Data("Error".utf8), response)
      },
      { _ in
        let response = try #require(v5Response(statusCode: 500))
        return (Data("Error".utf8), response)
      }
    ]
    let service = makeService()
    await #expect(throws: ServerError.server(500, "Error")) {
      try await service.setBlocking(enabled: true, duration: nil)
    }
    await #expect(throws: ServerError.server(500, "Error")) {
      try await service.setBlocking(enabled: false, duration: 300)
    }
  }

  @Test("getRecentBlocked throws on server error")
  func getRecentBlockedServerError() async throws {
    mockSession.handlers = [
      { _ in
        let response = try #require(v5Response(statusCode: 500))
        return (Data("Error".utf8), response)
      }
    ]
    await #expect(throws: ServerError.server(500, "Error")) {
      try await makeService().getRecentBlocked(
        forClientIp: nil,
        interval: DateInterval(start: Date().addingTimeInterval(-3600), end: Date())
      )
    }
  }

  @Test("getRecentBlocked reports an unreadable reply")
  func getRecentBlockedUnreadableReply() async throws {
    mockSession.handlers = [
      { _ in
        let response = try #require(v5Response())
        return (Data(#"{"not":"an array"}"#.utf8), response)
      }
    ]
    await #expect {
      try await makeService().getRecentBlocked(
        forClientIp: nil,
        interval: DateInterval(start: Date().addingTimeInterval(-3600), end: Date())
      )
    } throws: { error in
      guard case ServerError.decoding = error else {
        Issue.record("Expected decoding error, got \(error)")
        return false
      }
      return true
    }
  }

  @Test("getRecentBlocked passes client IP filter")
  func getRecentBlockedClientIP() async throws {
    mockSession.handlers = [
      { request in
        #expect(request.url?.absoluteString.contains("client=192.168.1.50") == true)
        let response = try #require(v5Response())
        return (Data(#"{"data":[]}"#.utf8), response)
      }
    ]
    let blocked = try await makeService().getRecentBlocked(
      forClientIp: "192.168.1.50",
      interval: DateInterval(start: Date().addingTimeInterval(-3600), end: Date())
    )
    #expect(blocked.isEmpty)
  }

  @Test("getRecentBlocked keeps only the requested client by IP")
  func getRecentBlockedFiltersClientByIP() async throws {
    let now = Date()
    let interval = DateInterval(start: now.addingTimeInterval(-3600), end: now)
    let timestamp = Int(now.addingTimeInterval(-600).timeIntervalSince1970)

    mockSession.handlers = [
      { _ in
        let response = try #require(v5Response())
        let json =
          "{\"data\":[[\"\(timestamp)\",\"A\",\"mine.com\",\"192.168.1.5\"," + "\"1\",\"Blocked\",\"0\"],"
          + "[\"\(timestamp)\",\"A\",\"theirs.com\",\"192.168.1.10\"," + "\"1\",\"Blocked\",\"0\"]]}"
        return (Data(json.utf8), response)
      }
    ]
    let blocked = try await makeService().getRecentBlocked(forClientIp: "192.168.1.5", interval: interval)
    #expect(blocked.map(\.domain) == ["mine.com"])
    #expect(mockSession.requests.count == 1, "IP clients need no name lookup")
    #expect(mockSession.requests.allSatisfy { $0.url?.query?.contains("getClientNames") != true })
  }

  @Test("getRecentBlocked matches the requested client by hostname")
  func getRecentBlockedFiltersClientByHostname() async throws {
    let now = Date()
    let interval = DateInterval(start: now.addingTimeInterval(-3600), end: now)
    let timestamp = Int(now.addingTimeInterval(-600).timeIntervalSince1970)

    mockSession.handlers = [
      { _ in
        let response = try #require(v5Response())
        let json =
          "{\"data\":[[\"\(timestamp)\",\"A\",\"from-mac.com\",\"MacBook.lan.\"," + "\"1\",\"Blocked\",\"0\"],"
          + "[\"\(timestamp)\",\"A\",\"from-phone.com\",\"phone.lan\"," + "\"1\",\"Blocked\",\"0\"]]}"
        return (Data(json.utf8), response)
      },
      { request in
        #expect(request.url?.query?.contains("getClientNames") == true)
        let json = #"{"clients":[{"name":"macbook.lan","ip":"192.168.1.5"}]}"#
        return (Data(json.utf8), try #require(v5Response()))
      }
    ]
    let blocked = try await makeService().getRecentBlocked(forClientIp: "192.168.1.5", interval: interval)
    #expect(blocked.map(\.domain) == ["from-mac.com"])
    #expect(mockSession.requests.count == 2)
  }

  @Test("getRecentBlocked returns all clients without a client filter")
  func getRecentBlockedWithoutClientFilter() async throws {
    let now = Date()
    let interval = DateInterval(start: now.addingTimeInterval(-3600), end: now)
    let timestamp = Int(now.addingTimeInterval(-600).timeIntervalSince1970)

    mockSession.handlers = [
      { _ in
        let response = try #require(v5Response())
        let json =
          "{\"data\":[[\"\(timestamp)\",\"A\",\"from-mac.com\",\"MacBook.lan.\"," + "\"1\",\"Blocked\",\"0\"],"
          + "[\"\(timestamp)\",\"A\",\"from-phone.com\",\"phone.lan\"," + "\"1\",\"Blocked\",\"0\"],"
          + "[\"\(timestamp)\",\"A\",\"mine.com\",\"192.168.1.5\"," + "\"1\",\"Blocked\",\"0\"]]}"
        return (Data(json.utf8), response)
      }
    ]
    let blocked = try await makeService().getRecentBlocked(forClientIp: nil, interval: interval)
    #expect(blocked.map(\.domain) == ["from-mac.com", "from-phone.com", "mine.com"])
    #expect(mockSession.requests.count == 1, "No client filter means no name lookup")
  }

  @Test("getRecentBlocked matches by IP only when the name lookup fails")
  func getRecentBlockedNameLookupFailureKeepsIPRows() async throws {
    let now = Date()
    let interval = DateInterval(start: now.addingTimeInterval(-3600), end: now)
    let timestamp = Int(now.addingTimeInterval(-600).timeIntervalSince1970)

    mockSession.handlers = [
      { _ in
        let response = try #require(v5Response())
        let json =
          "{\"data\":[[\"\(timestamp)\",\"A\",\"mine.com\",\"192.168.1.5\"," + "\"1\",\"Blocked\",\"0\"],"
          + "[\"\(timestamp)\",\"A\",\"from-mac.com\",\"macbook.lan\"," + "\"1\",\"Blocked\",\"0\"]]}"
        return (Data(json.utf8), response)
      },
      { _ in
        throw URLError(.notConnectedToInternet)
      }
    ]
    let blocked = try await makeService().getRecentBlocked(forClientIp: "192.168.1.5", interval: interval)
    #expect(blocked.map(\.domain) == ["mine.com"])
    #expect(mockSession.requests.count == 2)
  }

  @Test("getRecentBlocked rethrows cancellation during the client-name lookup")
  func getRecentBlockedNameLookupCancellationPropagates() async {
    let now = Date()
    let interval = DateInterval(start: now.addingTimeInterval(-3600), end: now)
    let timestamp = Int(now.addingTimeInterval(-600).timeIntervalSince1970)

    mockSession.handlers = [
      { _ in
        let response = try #require(v5Response())
        let json = "{\"data\":[[\"\(timestamp)\",\"A\",\"from-mac.com\",\"macbook.lan\",\"1\",\"Blocked\",\"0\"]]}"
        return (Data(json.utf8), response)
      },
      { _ in
        withUnsafeCurrentTask { $0?.cancel() }
        throw URLError(.cancelled)
      }
    ]
    let service = makeService()
    let task = Task {
      try await service.getRecentBlocked(forClientIp: "192.168.1.5", interval: interval)
    }
    await #expect(throws: CancellationError.self) { try await task.value }
  }

  @Test("addDomain throws on server error")
  func addDomainServerError() async throws {
    mockSession.handlers = [
      { _ in (Data(#"{"data":[]}"#.utf8), try #require(v5Response())) },
      { _ in
        let response = try #require(v5Response(statusCode: 500))
        return (Data("Error".utf8), response)
      }
    ]
    await #expect(throws: ServerError.server(500, "Error")) {
      try await makeService().addDomain("example.com", to: .allow, comment: nil)
    }
  }

  @Test("addDomain propagates list probe failure without writing")
  func addDomainProbeFailure() async throws {
    mockSession.handlers = [
      { request in
        #expect(request.url?.absoluteString.contains("add=") == false)
        return (Data("Error".utf8), try #require(v5Response(statusCode: 500)))
      }
    ]
    await #expect(throws: ServerError.server(500, "Error")) {
      try await makeService().addDomain("example.com", to: .allow, comment: nil)
    }
    #expect(mockSession.requests.count == 1)
  }

  @Test("deleteDomain throws on server error")
  func deleteDomainServerError() async throws {
    mockSession.handlers = [
      { _ in
        let response = try #require(v5Response(statusCode: 500))
        return (Data("Error".utf8), response)
      }
    ]
    await #expect(throws: ServerError.server(500, "Error")) {
      try await makeService().deleteDomain("example.com", from: .allow)
    }
  }
}

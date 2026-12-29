import Foundation
import HoleberryCoreTestSupport
import Testing

@testable import HoleberryCore

private func v6Response(statusCode: Int = 200) -> HTTPURLResponse? {
  let url = URL(string: "http://192.168.1.100/test")!
  return HTTPURLResponse(url: url, statusCode: statusCode, httpVersion: "HTTP/1.1", headerFields: nil)
}

@Suite("PiholeV6Service")
@MainActor
final class PiholeV6ServiceTests {
  private let mockSession = MockURLSession()

  private func makeService(
    authSession: (any AuthSessionProviding)? = nil,
    baseURL: String = "http://192.168.1.100"
  ) -> PiholeV6Service {
    let mockAuth = authSession ?? MockAuthSessionProvider()
    return PiholeV6Service(
      baseURL: URL(string: baseURL)!,
      urlSession: mockSession,
      authSession: mockAuth
    )
  }

  // MARK: - checkStatus

  @Test("checkStatus returns enabled")
  func checkStatusEnabled() async throws {
    mockSession.handlers = [
      { request in
        #expect(request.url?.path == "/api/dns/blocking")
        #expect(request.httpMethod == "GET")
        let response = try #require(v6Response())
        return (Data(#"{"blocking":"enabled"}"#.utf8), response)
      }
    ]
    let status = try await makeService().checkStatus()
    #expect(status == .enabled)
    #expect(mockSession.requests.count == 1)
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

  @Test("verifyCredential succeeds on a valid status flow")
  func verifyCredentialSucceeds() async throws {
    mockSession.handlers = [
      { request in
        #expect(request.url?.path == "/api/dns/blocking")
        #expect(request.httpMethod == "GET")
        let response = try #require(v6Response())
        return (Data(#"{"blocking":"enabled"}"#.utf8), response)
      }
    ]
    try await makeService().verifyCredential()
    #expect(mockSession.requests.count == 1)
  }

  @Test("checkStatus returns disabled with timer")
  func checkStatusDisabledWithTimer() async throws {
    mockSession.handlers = [
      { request in
        #expect(request.url?.path == "/api/dns/blocking")
        #expect(request.httpMethod == "GET")
        let response = try #require(v6Response())
        return (Data(#"{"blocking":"disabled","timer":180.0}"#.utf8), response)
      }
    ]
    let status = try await makeService().checkStatus()
    #expect(status == .disabled(.remaining(180.0)))
  }

  @Test("checkStatus keeps the timer value when blocking is not disabled")
  func checkStatusKeepsTimerValueWhenNotDisabled() async throws {
    mockSession.handlers = [
      { request in
        #expect(request.url?.path == "/api/dns/blocking")
        #expect(request.httpMethod == "GET")
        let response = try #require(v6Response())
        return (Data(#"{"blocking":"failure","timer":30}"#.utf8), response)
      }
    ]
    let status = try await makeService().checkStatus()
    #expect(status == .disabled(.remaining(30)))
  }

  @Test("checkStatus returns disabled without timer when missing")
  func checkStatusDisabledNoTimer() async throws {
    mockSession.handlers = [
      { request in
        #expect(request.url?.path == "/api/dns/blocking")
        #expect(request.httpMethod == "GET")
        let response = try #require(v6Response())
        return (Data(#"{"blocking":"disabled"}"#.utf8), response)
      }
    ]
    let status = try await makeService().checkStatus()
    #expect(status == .disabled(.indefinite))
  }

  @Test(
    "checkStatus reports an unknown timer when blocking is not disabled",
    arguments: [
      #"{"blocking":"failure","timer":null}"#,
      #"{"blocking":"unknown","timer":null}"#,
      #"{"timer":null}"#
    ]
  )
  func checkStatusUnknownTimerWhenNotDisabled(body: String) async throws {
    mockSession.handlers = [
      { request in
        #expect(request.url?.path == "/api/dns/blocking")
        let response = try #require(v6Response())
        return (Data(body.utf8), response)
      }
    ]
    let status = try await makeService().checkStatus()
    #expect(status == .disabled(.unknown))
  }

  @Test("checkStatus reports indefinite when blocking is disabled with a null timer")
  func checkStatusNullTimerIsIndefinite() async throws {
    mockSession.handlers = [
      { _ in
        let response = try #require(v6Response())
        return (Data(#"{"blocking":"disabled","timer":null}"#.utf8), response)
      }
    ]
    let status = try await makeService().checkStatus()
    #expect(status == .disabled(.indefinite))
  }

  @Test("omits X-FTL-SID header when the session provides an empty SID (password-less)")
  func checkStatusOmitsSIDHeaderWhenEmpty() async throws {
    let mockAuth = MockAuthSessionProvider()
    mockAuth.stubbedSID = ""
    mockAuth.isPasswordless = true
    mockSession.handlers = [
      { request in
        #expect(request.url?.path == "/api/dns/blocking")
        #expect(request.value(forHTTPHeaderField: "X-FTL-SID") == nil, "no session header for password-less servers")
        let response = try #require(v6Response())
        return (Data(#"{"blocking":"enabled"}"#.utf8), response)
      },
      { request in
        #expect(request.url?.path == "/api/dns/blocking")
        #expect(request.value(forHTTPHeaderField: "X-FTL-SID") == nil, "no session header for password-less servers")
        let response = try #require(v6Response())
        return (Data(#"{"blocking":"enabled"}"#.utf8), response)
      }
    ]
    let service = makeService(authSession: mockAuth)
    let status = try await service.checkStatus()
    #expect(status == .enabled)
    #expect(try await service.verifyCredential() == true)
  }

  @Test("attaches X-FTL-SID header for a real session")
  func checkStatusAttachesSIDHeader() async throws {
    let mockAuth = MockAuthSessionProvider()
    mockAuth.stubbedSID = "real-sid"
    mockSession.handlers = [
      { request in
        #expect(request.value(forHTTPHeaderField: "X-FTL-SID") == "real-sid")
        let response = try #require(v6Response())
        return (Data(#"{"blocking":"enabled"}"#.utf8), response)
      }
    ]
    let status = try await makeService(authSession: mockAuth).checkStatus()
    #expect(status == .enabled)
  }

  @Test("checkStatus throws on server error")
  func checkStatusServerError() async throws {
    mockSession.handlers = [
      { request in
        #expect(request.url?.path == "/api/dns/blocking")
        #expect(request.httpMethod == "GET")
        let response = try #require(v6Response(statusCode: 500))
        return (Data("Internal Server Error".utf8), response)
      }
    ]
    await #expect(throws: ServerError.server(500, "Internal Server Error")) {
      try await makeService().checkStatus()
    }
  }

  @Test("checkStatus throws on malformed JSON")
  func checkStatusMalformedJSON() async throws {
    mockSession.handlers = [
      { request in
        #expect(request.url?.path == "/api/dns/blocking")
        #expect(request.httpMethod == "GET")
        let response = try #require(v6Response())
        return (Data("{bad json}".utf8), response)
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

  // MARK: - setBlocking

  @Test("setBlocking enables")
  func setBlockingEnable() async throws {
    mockSession.handlers = [
      { request in
        #expect(request.url?.path == "/api/dns/blocking")
        #expect(request.httpMethod == "POST")
        let body = try #require(request.httpBody)
        let json = try JSONSerialization.jsonObject(with: body) as? [String: Any]
        #expect(json?["blocking"] as? Bool == true)
        #expect(json?["timer"] == nil)
        let response = try #require(v6Response())
        return (Data(#"{"blocking":true}"#.utf8), response)
      }
    ]
    try await makeService().setBlocking(enabled: true, duration: nil)
  }

  @Test("setBlocking disables with duration")
  func setBlockingDisableWithDuration() async throws {
    mockSession.handlers = [
      { request in
        #expect(request.url?.path == "/api/dns/blocking")
        #expect(request.httpMethod == "POST")
        let body = try #require(request.httpBody)
        let json = try JSONSerialization.jsonObject(with: body) as? [String: Any]
        #expect(json?["blocking"] as? Bool == false)
        #expect(json?["timer"] as? Int == 300)
        let response = try #require(v6Response())
        return (Data(#"{"blocking":false,"timer":300}"#.utf8), response)
      }
    ]
    try await makeService().setBlocking(enabled: false, duration: 300)
  }

  @Test("setBlocking disables indefinitely")
  func setBlockingDisableIndefinitely() async throws {
    mockSession.handlers = [
      { request in
        #expect(request.url?.path == "/api/dns/blocking")
        #expect(request.httpMethod == "POST")
        let body = try #require(request.httpBody)
        let json = try JSONSerialization.jsonObject(with: body) as? [String: Any]
        #expect(json?["blocking"] as? Bool == false)
        #expect(json?["timer"] == nil)
        let response = try #require(v6Response())
        return (Data(#"{"blocking":false}"#.utf8), response)
      }
    ]
    try await makeService().setBlocking(enabled: false, duration: nil)
  }

  // MARK: - getQuerySummary

  @Test("getQuerySummary decodes v6 format")
  func getQuerySummary() async throws {
    mockSession.handlers = [
      { request in
        #expect(request.url?.path == "/api/stats/summary")
        #expect(request.httpMethod == "GET")
        let response = try #require(v6Response())
        let data = Data(
          #"{"queries":{"total":5000,"blocked":250,"cached":1000,"forwarded":3750},"gravity":{"domains_being_blocked":450350,"last_update":1726223567}}"#
            .utf8)
        return (data, response)
      }
    ]
    let summary = try await makeService().getQuerySummary()
    #expect(summary.totalQueries == 5000)
    #expect(summary.totalBlocked == 250)
    #expect(summary.gravityLastUpdated == Date(timeIntervalSince1970: 1_726_223_567))
  }

  @Test("getQuerySummary treats zero last_update as nil")
  func getQuerySummaryZeroLastUpdate() async throws {
    mockSession.handlers = [
      { request in
        #expect(request.url?.path == "/api/stats/summary")
        #expect(request.httpMethod == "GET")
        let response = try #require(v6Response())
        let data = Data(
          #"{"queries":{"total":1,"blocked":0},"gravity":{"domains_being_blocked":0,"last_update":0}}"#.utf8)
        return (data, response)
      }
    ]
    let summary = try await makeService().getQuerySummary()
    #expect(summary.gravityLastUpdated == nil)
  }

  @Test("getQuerySummary throws on missing keys")
  func getQuerySummaryMissingKeys() async throws {
    mockSession.handlers = [
      { request in
        #expect(request.url?.path == "/api/stats/summary")
        #expect(request.httpMethod == "GET")
        let response = try #require(v6Response())
        return (Data(#"{"other":"data"}"#.utf8), response)
      }
    ]
    await #expect {
      try await makeService().getQuerySummary()
    } throws: { error in
      guard case ServerError.decoding(let message) = error else {
        Issue.record("Expected decoding error, got \(error)")
        return false
      }
      return message.hasPrefix("Unexpected summary format: ")
    }
  }

  @Test("getQuerySummary throws on server error")
  func getQuerySummaryServerError() async throws {
    mockSession.handlers = [
      { request in
        #expect(request.url?.path == "/api/stats/summary")
        #expect(request.httpMethod == "GET")
        let response = try #require(v6Response(statusCode: 500))
        return (Data("Error".utf8), response)
      }
    ]
    await #expect(throws: ServerError.server(500, "Error")) {
      try await makeService().getQuerySummary()
    }
  }

  // MARK: - getQueryCountHistory

  @Test("getQueryCountHistory decodes v6 history")
  func getQueryCountHistory() async throws {
    mockSession.handlers = [
      { request in
        #expect(request.url?.path == "/api/history")
        #expect(request.httpMethod == "GET")
        let response = try #require(v6Response())
        let data = Data(
          #"{"history":[{"timestamp":1704067500,"total":2134,"cached":525,"blocked":413,"forwarded":1196}],"took":0.003}"#
            .utf8)
        return (data, response)
      }
    ]
    let slots = try await makeService().getQueryCountHistory()
    #expect(
      slots == [
        QueryCountSlot(
          timestamp: Date(timeIntervalSince1970: 1_704_067_500), duration: 600, totalQueries: 2134, totalBlocked: 413)
      ])
  }

  @Test("getQueryCountHistory sorts v6 slots oldest first")
  func getQueryCountHistorySorted() async throws {
    mockSession.handlers = [
      { _ in
        let response = try #require(v6Response())
        let data = Data(
          #"{"history":[{"timestamp":1704068100,"total":5,"blocked":1},{"timestamp":1704067500,"total":3,"blocked":0}]}"#
            .utf8)
        return (data, response)
      }
    ]
    let slots = try await makeService().getQueryCountHistory()
    #expect(
      slots == [
        QueryCountSlot(
          timestamp: Date(timeIntervalSince1970: 1_704_067_500), duration: 600, totalQueries: 3, totalBlocked: 0),
        QueryCountSlot(
          timestamp: Date(timeIntervalSince1970: 1_704_068_100), duration: 600, totalQueries: 5, totalBlocked: 1)
      ])
  }

  @Test("getQueryCountHistory returns empty for empty v6 history")
  func getQueryCountHistoryEmpty() async throws {
    mockSession.handlers = [
      { _ in
        let response = try #require(v6Response())
        return (Data(#"{"history":[]}"#.utf8), response)
      }
    ]
    let slots = try await makeService().getQueryCountHistory()
    #expect(slots.isEmpty)
  }

  @Test("getQueryCountHistory throws decoding on missing v6 history")
  func getQueryCountHistoryUnexpected() async throws {
    mockSession.handlers = [
      { _ in
        let response = try #require(v6Response())
        return (Data("{}".utf8), response)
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
    }
  }

  // MARK: - getTopBlockedDomains

  @Test("getTopBlockedDomains requests blocked top domains")
  func getTopBlockedDomainsRequest() async throws {
    mockSession.handlers = [
      { request in
        #expect(request.url?.path == "/api/stats/top_domains")
        #expect(request.httpMethod == "GET")
        let components = URLComponents(url: try #require(request.url), resolvingAgainstBaseURL: false)
        let queryItems = try #require(components?.queryItems)
        #expect(queryItems.map { "\($0.name)=\($0.value ?? "")" } == ["blocked=true", "count=100"])
        let response = try #require(v6Response())
        return (Data(#"{"domains":[]}"#.utf8), response)
      }
    ]
    _ = try await makeService().getTopBlockedDomains(limit: 100)
  }

  @Test("getTopBlockedDomains ranks entries by count and domain")
  func getTopBlockedDomainsRanksEntries() async throws {
    mockSession.handlers = [
      { _ in
        let response = try #require(v6Response())
        let data = Data(
          #"{"domains":[{"domain":"b.example.com","count":5},{"domain":"a.example.com","count":5},{"domain":"c.example.com","count":9},{"domain":"d.example.com","count":0}],"total_queries":50,"blocked_queries":19,"took":0.1}"#
            .utf8)
        return (data, response)
      }
    ]
    let domains = try await makeService().getTopBlockedDomains(limit: 100)
    #expect(domains.map(\.domain) == ["c.example.com", "a.example.com", "b.example.com"])
    #expect(domains.map(\.count) == [9, 5, 5])
  }

  @Test("getTopBlockedDomains returns empty when domains are hidden")
  func getTopBlockedDomainsHidden() async throws {
    mockSession.handlers = [
      { _ in
        let response = try #require(v6Response())
        return (Data(#"{"domains":[],"total_queries":-1,"blocked_queries":-1}"#.utf8), response)
      }
    ]
    let domains = try await makeService().getTopBlockedDomains(limit: 100)
    #expect(domains.isEmpty)
  }

  @Test("getTopBlockedDomains throws decoding on malformed response")
  func getTopBlockedDomainsMalformed() async throws {
    mockSession.handlers = [
      { _ in
        let response = try #require(v6Response())
        return (Data("{}".utf8), response)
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

  @Test("getDeviceQueryCounts joins total and blocked by IP")
  func getDeviceQueryCountsJoinsTotalAndBlocked() async throws {
    let expected = [
      DeviceQueryCount(name: "LGwebOSTV.lan", ipAddress: "192.168.1.40", totalQueries: 100, totalBlocked: 40),
      DeviceQueryCount(name: nil, ipAddress: "192.168.1.9", totalQueries: 7, totalBlocked: 0)
    ]
    mockSession.asyncHandler = { request in
      #expect(request.url?.path == "/api/stats/top_clients")
      #expect(request.httpMethod == "GET")
      let components = URLComponents(url: try #require(request.url), resolvingAgainstBaseURL: false)
      let queryItems = try #require(components?.queryItems)
      let blocked = try #require(queryItems.first { $0.name == "blocked" }?.value)
      #expect(
        queryItems.map { "\($0.name)=\($0.value ?? "")" } == ["blocked=\(blocked)", "count=1000"]
      )
      let body: String
      if blocked == "false" {
        body =
          #"{"clients":[{"name":"LGwebOSTV.lan","ip":"192.168.1.40","count":100},{"name":"","ip":"192.168.1.9","count":7}],"total_queries":107,"blocked_queries":40}"#
      } else {
        #expect(blocked == "true")
        body =
          #"{"clients":[{"name":"LGwebOSTV.lan","ip":"192.168.1.40","count":40}],"total_queries":107,"blocked_queries":40}"#
      }
      let response = try #require(v6Response())
      return (Data(body.utf8), response)
    }

    let devices = try await makeService().getDeviceQueryCounts(limit: 1000)

    #expect(devices == expected)
    #expect(mockSession.requests.count == 2)
    let blockedValues = mockSession.requests.compactMap { request -> String? in
      guard let url = request.url,
        let components = URLComponents(url: url, resolvingAgainstBaseURL: false)
      else { return nil }
      return components.queryItems?.first { $0.name == "blocked" }?.value
    }
    #expect(blockedValues.sorted() == ["false", "true"])
  }

  @Test("Hidden devices give an empty list")
  func getDeviceQueryCountsHiddenDevices() async throws {
    mockSession.asyncHandler = { _ in
      let response = try #require(v6Response())
      return (
        Data(#"{"clients":[],"total_queries":-1,"blocked_queries":-1}"#.utf8),
        response
      )
    }

    let devices = try await makeService().getDeviceQueryCounts(limit: 1000)

    #expect(devices.isEmpty)
    #expect(mockSession.requests.count == 2)
  }

  @Test("Both device count requests are in flight at the same time")
  func getDeviceQueryCountsRequestsRunTogether() async throws {
    var arrived = 0
    mockSession.asyncHandler = { request in
      arrived += 1
      await waitUntil { arrived == 2 }
      let components = URLComponents(url: try #require(request.url), resolvingAgainstBaseURL: false)
      let blocked = try #require(components?.queryItems?.first { $0.name == "blocked" }?.value)
      let body: String
      if blocked == "false" {
        body =
          #"{"clients":[{"name":"LGwebOSTV.lan","ip":"192.168.1.40","count":100}],"total_queries":107,"blocked_queries":40}"#
      } else {
        body =
          #"{"clients":[{"name":"LGwebOSTV.lan","ip":"192.168.1.40","count":40}],"total_queries":107,"blocked_queries":40}"#
      }
      return (Data(body.utf8), try #require(v6Response()))
    }

    let devices = try await makeService().getDeviceQueryCounts(limit: 1000)

    #expect(
      devices == [
        DeviceQueryCount(name: "LGwebOSTV.lan", ipAddress: "192.168.1.40", totalQueries: 100, totalBlocked: 40)
      ])
  }

  @Test("A failed device count request throws", arguments: ["false", "true"])
  func getDeviceQueryCountsFailedRequest(failingBlocked: String) async throws {
    mockSession.asyncHandler = { request in
      let components = URLComponents(url: try #require(request.url), resolvingAgainstBaseURL: false)
      let blocked = try #require(components?.queryItems?.first { $0.name == "blocked" }?.value)
      if blocked == failingBlocked {
        return (Data("Error".utf8), try #require(v6Response(statusCode: 500)))
      }
      let body =
        #"{"clients":[{"name":"LGwebOSTV.lan","ip":"192.168.1.40","count":100}],"total_queries":107,"blocked_queries":40}"#
      return (Data(body.utf8), try #require(v6Response()))
    }

    await #expect(throws: ServerError.server(500, "Error")) {
      try await makeService().getDeviceQueryCounts(limit: 1000)
    }
  }

  // MARK: - refreshBlocklists

  @Test("refreshBlocklists POSTs with a long timeout")
  func refreshBlocklists() async throws {
    mockSession.handlers = [
      { request in
        #expect(request.url?.path == "/api/action/gravity")
        #expect(request.httpMethod == "POST")
        #expect(request.timeoutInterval == 900)
        let response = try #require(v6Response())
        return (Data("streamed output".utf8), response)
      }
    ]
    try await makeService().refreshBlocklists()
    #expect(mockSession.requests.count == 1)
  }

  @Test("refreshBlocklists throws on server error")
  func refreshBlocklistsServerError() async throws {
    mockSession.handlers = [
      { _ in
        let response = try #require(v6Response(statusCode: 500))
        return (Data("Error".utf8), response)
      }
    ]
    await #expect(throws: ServerError.server(500, "Error")) {
      try await makeService().refreshBlocklists()
    }
  }

  // MARK: - addDomain

  @Test("addDomain posts to v6 API")
  func addDomain() async throws {
    mockSession.handlers = [
      { request in
        #expect(request.url?.path == "/api/domains/allow/exact")
        #expect(request.httpMethod == "POST")
        let body = try #require(request.httpBody)
        let json = try JSONSerialization.jsonObject(with: body) as? [String: Any]
        #expect(json?["domain"] as? String == "example.com")
        let response = try #require(v6Response())
        let data = Data(
          #"""
          {"domains":[{"id":1,"domain":"example.com","type":"allow","comment":""}],
          "processed":{"success":[{"item":"example.com"}],"errors":[]}}
          """#.utf8)
        return (data, response)
      }
    ]
    let outcome = try await makeService().addDomain("example.com", to: .allow, comment: nil)
    #expect(outcome == .added)
  }

  // MARK: - deleteDomain

  @Test("deleteDomain sends DELETE to the allow list")
  func deleteDomain() async throws {
    mockSession.handlers = [
      { request in
        #expect(request.url?.path == "/api/domains/allow/exact/example.com")
        #expect(request.httpMethod == "DELETE")
        let response = try #require(v6Response())
        return (Data("OK".utf8), response)
      }
    ]
    try await makeService().deleteDomain("example.com", from: .allow)
  }

  @Test("deleteDomain sends DELETE to the deny list")
  func deleteDomainDeny() async throws {
    mockSession.handlers = [
      { request in
        #expect(request.url?.path == "/api/domains/deny/exact/ads.example")
        #expect(request.httpMethod == "DELETE")
        let response = try #require(v6Response())
        return (Data("OK".utf8), response)
      }
    ]
    try await makeService().deleteDomain("ads.example", from: .deny)
  }

  @Test("deleteDomain treats a missing entry as deleted")
  func deleteDomainMissingEntry() async throws {
    mockSession.handlers = [
      { request in
        #expect(request.url?.path == "/api/domains/allow/exact/gone.com")
        #expect(request.httpMethod == "DELETE")
        let response = try #require(v6Response(statusCode: 404))
        return (Data("Not found".utf8), response)
      }
    ]
    try await makeService().deleteDomain("gone.com", from: .allow)
  }

  @Test("getDomain answers nil when the exact entry is missing")
  func getDomainMissingEntry() async throws {
    mockSession.handlers = [
      { request in
        #expect(request.url?.path == "/api/domains/allow/exact/gone.com")
        #expect(request.httpMethod == "GET")
        let response = try #require(v6Response(statusCode: 404))
        return (Data("Not found".utf8), response)
      }
    ]
    let entry = try await makeService().getDomain("gone.com", from: .allow)
    #expect(entry == nil)
  }

  // MARK: - Add outcomes

  @Test("addDomain reports an existing entry on 409")
  func addDomainDuplicate() async throws {
    mockSession.handlers = [
      { request in
        #expect(request.url?.path == "/api/domains/allow/exact")
        #expect(request.httpMethod == "POST")
        return (Data("Conflict".utf8), try #require(v6Response(statusCode: 409)))
      }
    ]
    let outcome = try await makeService().addDomain(
      "dupe.com", to: .allow, comment: "uuid"
    )
    #expect(outcome == .alreadyPresent)
  }

  @Test("addDomain recognizes a duplicate in a 201 response")
  func addDomainDuplicate201() async throws {
    mockSession.handlers = [
      { _ in
        let body = #"""
          {"domains":[{"id":1,"domain":"dupe.com","type":"allow","comment":"manual"}],
          "processed":{"success":[],"errors":[{"item":"dupe.com",
          "error":"UNIQUE constraint failed: domainlist.domain, domainlist.type"}]}}
          """#
        return (Data(body.utf8), try #require(v6Response(statusCode: 201)))
      }
    ]
    let outcome = try await makeService().addDomain("dupe.com", to: .allow, comment: "uuid")
    #expect(outcome == .alreadyPresent)
  }

  @Test("addDomain recognizes a duplicate in a 400 response")
  func addDomainDuplicate400() async throws {
    mockSession.handlers = [
      { _ in
        let body = #"""
          {"error":{"key":"database_error","message":"Could not add to gravity database",
          "hint":"UNIQUE constraint failed: domainlist.domain, domainlist.type"}}
          """#
        return (Data(body.utf8), try #require(v6Response(statusCode: 400)))
      }
    ]
    let outcome = try await makeService().addDomain("dupe.com", to: .allow, comment: "uuid")
    #expect(outcome == .alreadyPresent)
  }

  @Test("addDomain recognizes the newer 400 duplicate hint")
  func addDomainDuplicate400Hint() async throws {
    mockSession.handlers = [
      { _ in
        let body = #"""
          {"error":{"key":"database_error","message":"Could not add to gravity database",
          "hint":"The item is already present"}}
          """#
        return (Data(body.utf8), try #require(v6Response(statusCode: 400)))
      }
    ]
    let outcome = try await makeService().addDomain("dupe.com", to: .allow, comment: "uuid")
    #expect(outcome == .alreadyPresent)
  }

  @Test("addDomain rejects unrelated errors containing the duplicate phrase", arguments: [201, 400])
  func addDomainUnrelatedDuplicatePhrase(statusCode: Int) async throws {
    let message = "Cannot insert because another database is already present"
    let body: String
    if statusCode == 400 {
      body = #"{"error":{"key":"database_error","message":"Could not add to gravity database","hint":"\#(message)"}}"#
    } else {
      body = #"{"domains":[],"processed":{"success":[],"errors":[{"item":"example.com","error":"\#(message)"}]}}"#
    }
    mockSession.handlers = [
      { _ in (Data(body.utf8), try #require(v6Response(statusCode: statusCode))) }
    ]
    let expectedMessage = statusCode == 400 ? body : message
    await #expect(throws: ServerError.server(statusCode, expectedMessage)) {
      try await makeService().addDomain("example.com", to: .allow, comment: "uuid")
    }
  }

  @Test("addDomain propagates other per-item insert failures")
  func addDomainInsertFailure() async throws {
    mockSession.handlers = [
      { _ in
        let body = #"""
          {"domains":[],"processed":{"success":[],"errors":[{"item":"example.com",
          "error":"attempt to write a readonly database"}]}}
          """#
        return (Data(body.utf8), try #require(v6Response(statusCode: 201)))
      }
    ]
    await #expect(throws: ServerError.server(201, "attempt to write a readonly database")) {
      try await makeService().addDomain("example.com", to: .allow, comment: "uuid")
    }
  }

  @Test("addDomain propagates unrelated 400 errors")
  func addDomainOther400() async throws {
    let body = #"""
      {"error":{"key":"database_error","message":"Could not add to gravity database",
      "hint":"attempt to write a readonly database"}}
      """#
    mockSession.handlers = [
      { _ in (Data(body.utf8), try #require(v6Response(statusCode: 400))) }
    ]
    await #expect(throws: ServerError.server(400, body)) {
      try await makeService().addDomain("example.com", to: .allow, comment: "uuid")
    }
  }

  @Test(
    "addDomain requires a confirmed insert",
    arguments: [
      "not JSON",
      #"{"domains":[]}"#,
      #"{"domains":[],"processed":{"success":[],"errors":[]}}"#,
      #"{"processed":{"success":"invalid","errors":[]}}"#
    ]
  )
  func addDomainUnconfirmed(body: String) async throws {
    mockSession.handlers = [
      { _ in (Data(body.utf8), try #require(v6Response(statusCode: 201))) }
    ]
    do {
      _ = try await makeService().addDomain("example.com", to: .allow, comment: "uuid")
      Issue.record("An unconfirmed insert must not be reported as added")
    } catch {
      guard case .decoding = error as? ServerError else {
        Issue.record("Expected a decoding error, got \(error)")
        return
      }
    }
  }

  @Test("addDomain reports a fresh entry")
  func addDomainAdded() async throws {
    mockSession.handlers = [
      { request in
        #expect(request.url?.path == "/api/domains/allow/exact")
        #expect(request.httpMethod == "POST")
        let body = #"""
          {"domains":[{"id":1,"domain":"example.com","type":"allow","comment":"uuid"}],
          "processed":{"success":[{"item":"example.com"}],"errors":[]}}
          """#
        return (Data(body.utf8), try #require(v6Response(statusCode: 201)))
      }
    ]
    let outcome = try await makeService().addDomain(
      "example.com", to: .allow, comment: "uuid"
    )
    #expect(outcome == .added)
  }

  // MARK: - getDomain(_:from:)

  @Test("Decorator forwards single-domain lookups to v6", arguments: [DomainListType.allow, .deny])
  func getDomainFromList(list: DomainListType) async throws {
    let listName = list == .allow ? "allow" : "deny"
    mockSession.handlers = [
      { request in
        #expect(request.httpMethod == "GET")
        #expect(request.url?.path == "/api/domains/\(listName)/exact/example.com")
        let body = """
          {"domains":[{"id":1,"domain":"example.com","type":"\(listName)","enabled":false,"comment":"manual"}]}
          """
        return (Data(body.utf8), try #require(v6Response()))
      }
    ]
    let service: any DNSControlClient = makeService()
    let entry = try #require(try await service.getDomain("example.com", from: list))
    #expect(entry.domain == "example.com")
    #expect(entry.type == list.rawValue)
    #expect(entry.enabled == false)
    #expect(mockSession.requests.count == 1)
  }

  // MARK: - getDomains(from:)

  @Test("getDomains(from:) reads the list-specific endpoint")
  func getDomainsFromList() async throws {
    mockSession.handlers = [
      { request in
        #expect(request.url?.path == "/api/domains/allow/exact")
        #expect(request.httpMethod == "GET")
        let body = #"""
          {"domains":[
            {"id":1,"domain":"example.com","type":"allow","kind":"exact","comment":"","enabled":true},
            {"id":2,"domain":"other.example","type":"allow","kind":"exact","comment":"manual"}
          ]}
          """#
        return (Data(body.utf8), try #require(v6Response()))
      },
      { request in
        #expect(request.url?.path == "/api/domains/deny/exact")
        #expect(request.httpMethod == "GET")
        let body =
          #"{"domains":[{"id":3,"domain":"ads.example","type":"deny","kind":"exact","comment":"","enabled":true}]}"#
        return (Data(body.utf8), try #require(v6Response()))
      }
    ]
    let allow = try await makeService().getDomains(from: .allow)
    #expect(allow.map(\.domain) == ["example.com", "other.example"])
    #expect(allow.last?.comment == "manual")
    #expect(allow.allSatisfy { $0.type == DomainListType.allow.rawValue })
    let deny = try await makeService().getDomains(from: .deny)
    #expect(deny.map(\.domain) == ["ads.example"])
    #expect(deny.first?.type == DomainListType.deny.rawValue)
  }

  @Test("getDomains(from:) returns an empty list")
  func getDomainsEmpty() async throws {
    mockSession.handlers = [
      { request in
        #expect(request.url?.path == "/api/domains/deny/exact")
        #expect(request.httpMethod == "GET")
        let response = try #require(v6Response())
        return (Data(#"{"domains":[]}"#.utf8), response)
      }
    ]
    #expect(try await makeService().getDomains(from: .deny).isEmpty)
  }

  @Test("getDomains(from:) throws on server error")
  func getDomainsServerError() async throws {
    mockSession.handlers = [
      { request in
        #expect(request.url?.path == "/api/domains/allow/exact")
        #expect(request.httpMethod == "GET")
        let response = try #require(v6Response(statusCode: 500))
        return (Data("Error".utf8), response)
      }
    ]
    await #expect(throws: ServerError.server(500, "Error")) {
      try await makeService().getDomains(from: .allow)
    }
  }

  // MARK: - getRecentBlocked

  @Test("getRecentBlocked parses v6 response")
  func getRecentBlocked() async throws {
    mockSession.handlers = [
      { request in
        #expect(request.url?.path == "/api/queries")
        #expect(request.httpMethod == "GET")
        let items = URLComponents(url: try #require(request.url), resolvingAgainstBaseURL: false)?.queryItems ?? []
        #expect(items.contains(URLQueryItem(name: "upstream", value: "blocklist")))
        #expect(!items.contains { $0.name == "status" })
        #expect(request.url?.query?.contains("length=") == true)
        #expect(request.url?.query?.contains("from=") == true)
        #expect(request.url?.query?.contains("until=") == true)
        let response = try #require(v6Response())
        let data = Data(
          #"""
          {"queries":[
            {"domain":"doubleclick.net","time":1717200000.0,"client":{"ip":"192.168.1.5"},"status":"GRAVITY"},
            {"domain":"ads.com","time":1717200060.0,"client":{"ip":"192.168.1.10"},"status":"GRAVITY"}
          ]}
          """#.utf8)
        return (data, response)
      }
    ]
    let blocked = try await makeService().getRecentBlocked(
      forClientIp: nil,
      interval: DateInterval(start: Date().addingTimeInterval(-3600), end: Date())
    )
    #expect(blocked.count == 2)
    #expect(blocked[0].domain == "doubleclick.net")
    #expect(blocked[1].domain == "ads.com")
  }

  @Test(
    "getRecentBlocked lists only blocks from Pi-hole rules",
    arguments: [
      "GRAVITY", "REGEX", "DENYLIST", "GRAVITY_CNAME", "REGEX_CNAME", "DENYLIST_CNAME",
      "EXTERNAL_BLOCKED_IP", "EXTERNAL_BLOCKED_NULL", "EXTERNAL_BLOCKED_NXRA", "EXTERNAL_BLOCKED_EDE15",
      "DBBUSY", "SPECIAL_DOMAIN", "FORWARDED", "CACHE", "FUTURE_STATUS"
    ]
  )
  func recentBlockedStatus(_ status: String) async throws {
    mockSession.handlers = [
      { _ in
        let response = try #require(v6Response())
        let data = Data(
          #"""
          {"queries":[
            {"domain":"example.com","time":1717200000.0,"client":{"ip":"192.168.1.5"},"status":"\#(status)"}
          ]}
          """#.utf8)
        return (data, response)
      }
    ]
    let blocked = try await makeService().getRecentBlocked(
      forClientIp: nil,
      interval: DateInterval(start: Date().addingTimeInterval(-3600), end: Date())
    )
    let ruleBlocked = ["GRAVITY", "REGEX", "DENYLIST", "GRAVITY_CNAME", "REGEX_CNAME", "DENYLIST_CNAME"]
    #expect(blocked.map(\.domain) == (ruleBlocked.contains(status) ? ["example.com"] : []))
    #expect(mockSession.requests.count == 1)
  }

  @Test("getRecentBlocked drops rows without a rule block and keeps the others")
  func recentBlockedMixedRows() async throws {
    mockSession.handlers = [
      { _ in
        let response = try #require(v6Response())
        let data = Data(
          #"""
          {"queries":[
            {"domain":"example.com","time":1717200000.0,"client":{"ip":"192.168.1.5"}},
            {"domain":"example.com","time":1717200060.0,"client":{"ip":"192.168.1.5"},"status":"EXTERNAL_BLOCKED_IP"},
            {"domain":"example.com","time":1717200120.0,"client":{"ip":"192.168.1.5"},"status":"DENYLIST"}
          ]}
          """#.utf8)
        return (data, response)
      }
    ]
    let blocked = try await makeService().getRecentBlocked(
      forClientIp: nil,
      interval: DateInterval(start: Date().addingTimeInterval(-3600), end: Date())
    )
    #expect(blocked.map(\.domain) == ["example.com"])
  }

  @Test("getRecentBlocked returns empty for no results")
  func getRecentBlockedEmpty() async throws {
    mockSession.handlers = [
      { request in
        #expect(request.url?.path == "/api/queries")
        #expect(request.httpMethod == "GET")
        let response = try #require(v6Response())
        return (Data(#"{"queries":[]}"#.utf8), response)
      }
    ]
    let blocked = try await makeService().getRecentBlocked(
      forClientIp: nil,
      interval: DateInterval(start: Date().addingTimeInterval(-3600), end: Date())
    )
    #expect(blocked.isEmpty)
  }

  @Test("getRecentBlocked throws on server error")
  func getRecentBlockedServerError() async throws {
    mockSession.handlers = [
      { request in
        #expect(request.url?.path == "/api/queries")
        #expect(request.httpMethod == "GET")
        let response = try #require(v6Response(statusCode: 500))
        return (Data("Error".utf8), response)
      }
    ]
    await #expect(throws: ServerError.server(500, "Error")) {
      try await makeService().getRecentBlocked(
        forClientIp: nil,
        interval: DateInterval(start: Date(), end: Date())
      )
    }
  }

  // MARK: - Auth lifecycle

  @Test("close closes the auth session once and does not release the transport itself")
  func close() async {
    let mockAuth = MockAuthSessionProvider()
    let service = makeService(authSession: mockAuth)
    await service.close()
    await service.close()
    #expect(mockAuth.closeCallCount == 1, "a second close must not close the auth session again")
    #expect(
      mockSession.invalidateAndCancelCallCount == 0,
      "the v6 service must leave transport release to the auth session")
    #expect(mockSession.requests.isEmpty)
  }

  @Test("close waits for the auth session close to finish")
  func closeWaitsForAuthSessionClose() async {
    let mockAuth = MockAuthSessionProvider()
    let closeGate = CallGate()
    mockAuth.closeHandler = {
      await closeGate.wait()
    }
    let service = makeService(authSession: mockAuth)

    let closeReturned = CompletionFlag()
    let closeTask = Task { @MainActor in
      await service.close()
      closeReturned.isSet = true
    }
    await waitUntil { closeGate.waitingCount == 1 }
    #expect(closeReturned.isSet == false, "close must await the auth session close")

    closeGate.releaseAll()
    await waitUntil { closeReturned.isSet }
    if closeReturned.isSet { await closeTask.value }
    #expect(closeReturned.isSet)
    #expect(mockAuth.closeCallCount == 1)
    #expect(mockSession.invalidateAndCancelCallCount == 0)
  }

  @Test("Concurrent close closes the auth session once, after the first close finishes")
  func concurrentCloseCallsAuthCloseOnce() async {
    let mockAuth = MockAuthSessionProvider()
    let closeGate = CallGate()
    mockAuth.closeHandler = {
      await closeGate.wait()
    }
    let service = makeService(authSession: mockAuth)

    let firstClose = Task { await service.close() }
    await waitUntil { closeGate.waitingCount == 1 }

    // A second close must return at once; run it in a task so this test cannot
    // deadlock on the gate if the service does not guard against it.
    let secondCloseReturned = CompletionFlag()
    let secondClose = Task { @MainActor in
      await service.close()
      secondCloseReturned.isSet = true
    }
    await waitUntil { secondCloseReturned.isSet }
    #expect(secondCloseReturned.isSet, "a second close must return without waiting for the first")
    #expect(mockAuth.closeCallCount == 1, "a second close must not close the auth session again")
    #expect(
      mockSession.invalidateAndCancelCallCount == 0,
      "the v6 service must leave transport release to the auth session")

    closeGate.releaseAll()
    await firstClose.value
    await secondClose.value
    #expect(mockAuth.closeCallCount == 1)
    #expect(mockSession.invalidateAndCancelCallCount == 0)
  }

  @Test("close lets the late login DELETE finish before invalidating")
  func closeLetsLateLoginDeleteFinishBeforeInvalidating() async {
    let loginGate = CallGate()
    mockSession.asyncHandler = { request in
      if request.httpMethod == "POST" {
        await loginGate.wait()
        let body = #"{"session":{"sid":"sid-1","csrf":"csrf","validity":3600,"totp":false}}"#
        return (Data(body.utf8), try #require(v6Response()))
      }
      if request.httpMethod == "DELETE" {
        return (Data(), try #require(v6Response(statusCode: 204)))
      }
      throw ServerError.unknown("Unexpected request in late login close test")
    }

    let auth = AuthV6SessionProvider(
      host: URL(string: "http://192.168.1.100")!,
      password: "test-password",
      urlSession: mockSession
    )
    let service = makeService(authSession: auth)

    let call = Task { try await service.checkStatus() }
    await waitUntil { loginGate.waitingCount == 1 }

    let closeReturned = CompletionFlag()
    let closeTask = Task { @MainActor in
      await service.close()
      closeReturned.isSet = true
    }
    await waitUntil { closeReturned.isSet }
    #expect(closeReturned.isSet, "close must not wait for the pending login")
    await settle()
    #expect(
      mockSession.invalidateAndCancelCallCount == 0,
      "close must not invalidate the URLSession while the login is in flight")

    loginGate.releaseFirst()
    if closeReturned.isSet { await closeTask.value }

    await waitUntil { mockSession.invalidateAndCancelCallCount == 1 }
    #expect(
      mockSession.requests.filter { $0.httpMethod == "DELETE" }.count == 1,
      "the late DELETE must be recorded before the URLSession is invalidated")
    #expect(
      mockSession.requests.first { $0.httpMethod == "DELETE" }?
        .value(forHTTPHeaderField: "X-FTL-SID") == "sid-1")
    #expect(
      mockSession.events == ["POST", "DELETE", "invalidate"],
      "the late DELETE must be sent before the transport is invalidated")

    _ = try? await call.value
  }

  // MARK: - Allowlist routing

  @Test("addDomain routes to the allow list")
  func addDomainAllowlistRouting() async throws {
    mockSession.handlers = [
      { request in
        #expect(request.url?.path == "/api/domains/allow/exact")
        #expect(request.httpMethod == "POST")
        let body = try #require(request.httpBody)
        let json = try JSONSerialization.jsonObject(with: body) as? [String: Any]
        #expect(json?["domain"] as? String == "example.com")
        let response = try #require(v6Response())
        let data = Data(
          #"""
          {"domains":[{"id":1,"domain":"example.com","type":"allow","comment":""}],
          "processed":{"success":[{"item":"example.com"}],"errors":[]}}
          """#.utf8)
        return (data, response)
      }
    ]
    #expect(try await makeService().addDomain("example.com", to: .allow, comment: nil) == .added)
  }

  // MARK: - Error branches

  @Test("setBlocking throws on server error")
  func setBlockingServerError() async throws {
    mockSession.handlers = [
      { request in
        #expect(request.url?.path == "/api/dns/blocking")
        #expect(request.httpMethod == "POST")
        let response = try #require(v6Response(statusCode: 500))
        return (Data("Error".utf8), response)
      }
    ]
    await #expect(throws: ServerError.server(500, "Error")) {
      try await makeService().setBlocking(enabled: true, duration: nil)
    }
  }

  @Test("addDomain throws on server error")
  func addDomainServerError() async throws {
    mockSession.handlers = [
      { request in
        #expect(request.url?.path == "/api/domains/allow/exact")
        #expect(request.httpMethod == "POST")
        let response = try #require(v6Response(statusCode: 500))
        return (Data("Error".utf8), response)
      }
    ]
    await #expect(throws: ServerError.server(500, "Error")) {
      try await makeService().addDomain("example.com", to: .allow, comment: nil)
    }
  }

  @Test("deleteDomain throws on server error")
  func deleteDomainServerError() async throws {
    mockSession.handlers = [
      { request in
        #expect(request.url?.path == "/api/domains/allow/exact/example.com")
        #expect(request.httpMethod == "DELETE")
        let response = try #require(v6Response(statusCode: 500))
        return (Data("Error".utf8), response)
      }
    ]
    await #expect(throws: ServerError.server(500, "Error")) {
      try await makeService().deleteDomain("example.com", from: .allow)
    }
  }

  @Test("getRecentBlocked throws on decode failure")
  func getRecentBlockedDecodeFailure() async throws {
    mockSession.handlers = [
      { request in
        #expect(request.url?.path == "/api/queries")
        #expect(request.httpMethod == "GET")
        let response = try #require(v6Response())
        return (Data("{bad json}".utf8), response)
      }
    ]
    await #expect {
      try await makeService().getRecentBlocked(
        forClientIp: nil,
        interval: DateInterval(start: Date(), end: Date())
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
        #expect(request.url?.path == "/api/queries")
        #expect(request.httpMethod == "GET")
        #expect(request.url?.query?.contains("client_ip=192.168.1.50") == true)
        let response = try #require(v6Response())
        return (Data(#"{"queries":[]}"#.utf8), response)
      }
    ]
    let blocked = try await makeService().getRecentBlocked(
      forClientIp: "192.168.1.50",
      interval: DateInterval(start: Date().addingTimeInterval(-3600), end: Date())
    )
    #expect(blocked.isEmpty)
  }

  @Test("getRecentBlocked keeps a base sub-path")
  func getRecentBlockedKeepsBaseSubPath() async throws {
    mockSession.handlers = [
      { request in
        #expect(request.url?.path == "/pihole/api/queries")
        #expect(request.httpMethod == "GET")
        let response = try #require(v6Response())
        return (Data(#"{"queries":[]}"#.utf8), response)
      }
    ]
    let blocked = try await makeService(baseURL: "http://192.168.1.100/pihole").getRecentBlocked(
      forClientIp: nil,
      interval: DateInterval(start: Date().addingTimeInterval(-3600), end: Date())
    )
    #expect(blocked.isEmpty)
  }

  @Test("getDomains(from:) throws on decode failure")
  func getDomainsDecodeFailure() async throws {
    mockSession.handlers = [
      { request in
        #expect(request.url?.path == "/api/domains/allow/exact")
        #expect(request.httpMethod == "GET")
        let response = try #require(v6Response())
        return (Data("{bad json}".utf8), response)
      }
    ]
    await #expect {
      try await makeService().getDomains(from: .allow)
    } throws: { error in
      guard case ServerError.decoding = error else {
        Issue.record("Expected decoding error, got \(error)")
        return false
      }
      return true
    }
  }
}

import Foundation
import Testing

@testable import HoleberryCore

/// End-to-end proof of the v5 disable countdown.
///
/// `api.php?disable=N` runs `pihole disable Ns` and writes
/// `(time() + N) * 1000` to `/var/www/html/custom_disable_timer`. The web
/// server serves that file without authentication at `/custom_disable_timer`.
/// `api.php?enable` and an indefinite `api.php?disable` delete it.
///
/// These live in `PiholeIntegrationTests` so they inherit its `.serialized`
/// trait: they change shared blocking state on the same containers.
extension PiholeIntegrationTests {
  @Test(
    "timed disable reports a countdown",
    arguments: IntegrationEnvironment.v5Targets
  )
  func timedDisableReportsCountdown(_ target: IntegrationTarget) async throws {
    try await withContext(target) { context in
      context.registerBlockingRestoration(enabled: true)
      let token = try await context.cli.v5Token(on: context.container)
      try await enableBlocking(context, token: token)
      _ = try await pollTimerUntilAbsent(context, timeout: .seconds(5))

      let started = Date()
      _ = try await disable(seconds: 60, context: context, token: token)

      // `?status` can report disabled before the file is written, so wait for a
      // non-nil countdown rather than for any disabled status.
      var observed: TimeInterval?
      try await pollUntil(
        timeout: .seconds(10),
        description: "v5 checkStatus reports a timed disable"
      ) {
        let status = try await context.service.checkStatus()
        if case .disabled(let remaining) = status, let remaining {
          observed = remaining
          return true
        }
        return false
      }
      let remaining = try #require(observed)
      #expect(remaining >= 50 && remaining <= 61)

      // The raw file documents the deadline format the service reads.
      let timer = try await pollTimerUntilPresent(context, timeout: .seconds(5))
      #expect(timer.status == 200)
      let written = try #require(deadline(from: timer))
      let lower = Int64((started.timeIntervalSince1970 + 50) * 1_000)
      let upper = Int64((started.timeIntervalSince1970 + 70) * 1_000)
      #expect(
        written >= lower && written <= upper,
        "\(target.rawValue) deadline \(written) is outside [\(lower), \(upper)]"
      )

      try await enableBlocking(context, token: token)
      #expect(try await context.service.checkStatus() == .enabled)
    }
  }

  @Test(
    "enable reports enabled and deletes the deadline",
    arguments: IntegrationEnvironment.v5Targets
  )
  func enableReportsEnabled(_ target: IntegrationTarget) async throws {
    try await withContext(target) { context in
      context.registerBlockingRestoration(enabled: true)
      let token = try await context.cli.v5Token(on: context.container)
      try await enableBlocking(context, token: token)
      _ = try await pollTimerUntilAbsent(context, timeout: .seconds(5))

      _ = try await disable(seconds: 60, context: context, token: token)
      try await pollUntil(
        timeout: .seconds(5),
        description: "the timed disable is visible to the service"
      ) {
        let status = try await context.service.checkStatus()
        if case .disabled(let remaining) = status, remaining != nil {
          return true
        }
        return false
      }

      let enable = try await get(
        apiURL(
          context,
          query: [
            URLQueryItem(name: "enable", value: nil),
            URLQueryItem(name: "auth", value: token)
          ]),
        session: context.session
      )
      #expect(enable.status == 200)
      try await pollUntil(
        timeout: .seconds(5),
        description: "v5 checkStatus reports enabled after enable"
      ) {
        try await context.service.checkStatus() == .enabled
      }

      let absent = try await pollTimerUntilAbsent(context, timeout: .seconds(5))
      switch target {
      case .v5:
        #expect(absent.status == 404, "v5 timer file is served by the web root and disappears")
      case .v5Legacy:
        // Web v5.17 answers any unknown root path with the admin splash page.
        #expect(absent.status == 200)
        #expect(deadline(from: absent) == nil, "the splash page must not parse as a deadline")
        #expect(
          absent.body.localizedCaseInsensitiveContains("<html"),
          "v5-legacy serves the splash page, not a leftover timer file")
      case .v6, .v6Open:
        Issue.record("unexpected v6 target")
      }

      try await enableBlocking(context, token: token)
    }
  }

  @Test(
    "natural expiry leaves a stale deadline but reports enabled",
    arguments: IntegrationEnvironment.v5Targets
  )
  func naturalExpiryReportsEnabled(_ target: IntegrationTarget) async throws {
    try await withContext(target) { context in
      context.registerBlockingRestoration(enabled: true)
      let token = try await context.cli.v5Token(on: context.container)
      try await enableBlocking(context, token: token)
      _ = try await pollTimerUntilAbsent(context, timeout: .seconds(5))

      let started = Date()
      _ = try await disable(seconds: 3, context: context, token: token)
      try await pollBlocking("disabled", context: context, token: token, timeout: .seconds(5))

      let writtenResponse = try await pollTimerUntilPresent(context, timeout: .seconds(2))
      let written = try #require(deadline(from: writtenResponse))
      let lower = Int64((started.timeIntervalSince1970 + 1) * 1_000)
      let upper = Int64((started.timeIntervalSince1970 + 5) * 1_000)
      #expect(
        written >= lower && written <= upper,
        "\(target.rawValue) deadline \(written) is outside [\(lower), \(upper)]"
      )

      try await pollUntil(
        timeout: .seconds(15),
        description: "v5 checkStatus reports enabled after the timed disable expires"
      ) {
        try await context.service.checkStatus() == .enabled
      }

      let after = try await readTimer(context)
      #expect(after.status == 200)
      let stale = try #require(deadline(from: after))
      #expect(stale == written, "natural expiry must not rewrite or remove the deadline")
      let now = Int64(Date().timeIntervalSince1970 * 1_000)
      #expect(stale <= now, "the stale deadline must be in the past")

      try await enableBlocking(context, token: token)
    }
  }

  @Test(
    "indefinite disable reports no countdown",
    arguments: IntegrationEnvironment.v5Targets
  )
  func indefiniteDisableReportsNoCountdown(_ target: IntegrationTarget) async throws {
    try await withContext(target) { context in
      context.registerBlockingRestoration(enabled: true)
      let token = try await context.cli.v5Token(on: context.container)
      try await enableBlocking(context, token: token)
      _ = try await pollTimerUntilAbsent(context, timeout: .seconds(5))

      // Seed a timed disable so the file exists before the indefinite one.
      _ = try await disable(seconds: 60, context: context, token: token)
      try await pollUntil(
        timeout: .seconds(5),
        description: "the seeded timed disable is visible to the service"
      ) {
        let status = try await context.service.checkStatus()
        if case .disabled(let remaining) = status, remaining != nil {
          return true
        }
        return false
      }

      let response = try await disable(seconds: nil, context: context, token: token)
      #expect(response.status == 200)

      // The web server can keep serving the deleted file from its stat cache
      // for about a second; poll until the service reports an indefinite disable.
      try await pollUntil(
        timeout: .seconds(5),
        description: "v5 checkStatus reports an indefinite disable"
      ) {
        try await context.service.checkStatus() == .disabled(remainingSeconds: nil)
      }

      let absent = try await pollTimerUntilAbsent(context, timeout: .seconds(5))
      switch target {
      case .v5:
        #expect(absent.status == 404, "v5 timer file is served by the web root and disappears")
      case .v5Legacy:
        // Web v5.17 answers any unknown root path with the admin splash page.
        #expect(absent.status == 200)
        #expect(deadline(from: absent) == nil, "the splash page must not parse as a deadline")
        #expect(
          absent.body.localizedCaseInsensitiveContains("<html"),
          "v5-legacy serves the splash page, not a leftover timer file")
      case .v6, .v6Open:
        Issue.record("unexpected v6 target")
      }

      try await enableBlocking(context, token: token)
    }
  }

  // MARK: - Raw web API helpers

  private struct RawHTTPResponse {
    let status: Int
    let body: String
  }

  private struct StatusPayload: Decodable {
    let status: String
  }

  private func get(_ url: URL, session: URLSession) async throws -> RawHTTPResponse {
    let (data, response) = try await session.data(from: url)
    let http = try #require(response as? HTTPURLResponse, "\(url.path) did not return an HTTP response")
    let body = try #require(String(data: data, encoding: .utf8), "\(url.path) returned non-UTF-8 data")
    return RawHTTPResponse(status: http.statusCode, body: body)
  }

  private func apiURL(_ context: IntegrationContext, query: [URLQueryItem]) throws -> URL {
    let endpoint = context.baseURL.appendingPathComponent("/admin/api.php")
    var components = try #require(URLComponents(url: endpoint, resolvingAgainstBaseURL: false))
    components.queryItems = query
    return try #require(components.url)
  }

  /// Sends `?disable` with the given duration, or `?disable` with no value for
  /// an indefinite disable.
  @discardableResult
  private func disable(
    seconds: Int?,
    context: IntegrationContext,
    token: String
  ) async throws -> RawHTTPResponse {
    let response = try await get(
      apiURL(
        context,
        query: [
          URLQueryItem(name: "disable", value: seconds.map(String.init)),
          URLQueryItem(name: "auth", value: token)
        ]),
      session: context.session
    )
    #expect(response.status == 200, "v5 disable returned \(response.status): \(response.body.prefix(120))")
    return response
  }

  private func enableBlocking(_ context: IntegrationContext, token: String) async throws {
    let response = try await get(
      apiURL(
        context,
        query: [
          URLQueryItem(name: "enable", value: nil),
          URLQueryItem(name: "auth", value: token)
        ]),
      session: context.session
    )
    #expect(response.status == 200, "v5 enable returned \(response.status): \(response.body.prefix(120))")
    try await pollBlocking("enabled", context: context, token: token, timeout: .seconds(10))
  }

  private func pollBlocking(
    _ expected: String,
    context: IntegrationContext,
    token: String,
    timeout: Duration
  ) async throws {
    try await pollUntil(
      timeout: timeout,
      interval: .milliseconds(250),
      description: "v5 blocking is \(expected)"
    ) {
      try await blockingStatus(context, token: token) == expected
    }
  }

  private func blockingStatus(_ context: IntegrationContext, token: String) async throws -> String {
    let response = try await get(
      apiURL(
        context,
        query: [
          URLQueryItem(name: "status", value: nil),
          URLQueryItem(name: "auth", value: token)
        ]),
      session: context.session
    )
    try #require(response.status == 200, "v5 status returned \(response.status): \(response.body.prefix(120))")
    return try JSONDecoder().decode(StatusPayload.self, from: Data(response.body.utf8)).status
  }

  private func readTimer(_ context: IntegrationContext) async throws -> RawHTTPResponse {
    try await get(
      context.baseURL.appendingPathComponent("/custom_disable_timer"),
      session: context.session
    )
  }

  /// The timer file is a bare epoch-milliseconds integer. The v5.17 root
  /// catch-all returns an HTML splash page instead, which must not parse.
  private func deadline(from response: RawHTTPResponse) -> Int64? {
    guard response.status == 200 else {
      return nil
    }
    let body = response.body.trimmingCharacters(in: .whitespacesAndNewlines)
    guard let value = Int64(body), value > 0 else {
      return nil
    }
    return value
  }

  private func pollTimerUntilPresent(
    _ context: IntegrationContext,
    timeout: Duration
  ) async throws -> RawHTTPResponse {
    var last: RawHTTPResponse?
    try await pollUntil(
      timeout: timeout,
      interval: .milliseconds(250),
      description: "the v5 custom disable timer file exists"
    ) {
      let response = try await readTimer(context)
      last = response
      return deadline(from: response) != nil
    }
    return try #require(last)
  }

  private func pollTimerUntilAbsent(
    _ context: IntegrationContext,
    timeout: Duration
  ) async throws -> RawHTTPResponse {
    var last: RawHTTPResponse?
    try await pollUntil(
      timeout: timeout,
      interval: .milliseconds(250),
      description: "the v5 custom disable timer file is absent"
    ) {
      let response = try await readTimer(context)
      last = response
      return isTimerAbsent(response)
    }
    return try #require(last)
  }

  private func isTimerAbsent(_ response: RawHTTPResponse) -> Bool {
    switch response.status {
    case 404:
      return true
    case 200:
      return deadline(from: response) == nil
    default:
      return false
    }
  }
}

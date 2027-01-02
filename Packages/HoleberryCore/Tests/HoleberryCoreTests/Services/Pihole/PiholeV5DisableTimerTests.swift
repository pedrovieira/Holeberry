import Foundation
import HoleberryCoreTestSupport
import Testing

@testable import HoleberryCore

private let disableTimerBaseURL = URL(string: "http://192.168.1.100")!

private func disableTimerResponse(
  url: URL,
  statusCode: Int = 200,
  date: Date? = nil
) -> HTTPURLResponse? {
  var headerFields: [String: String] = [:]
  if let date {
    headerFields["Date"] = imfDate(date)
  }
  return HTTPURLResponse(
    url: url, statusCode: statusCode, httpVersion: "HTTP/1.1", headerFields: headerFields)
}

private func imfDate(_ date: Date) -> String {
  let formatter = DateFormatter()
  formatter.locale = Locale(identifier: "en_US_POSIX")
  formatter.timeZone = TimeZone(secondsFromGMT: 0)
  formatter.dateFormat = "EEE, dd MMM yyyy HH:mm:ss zzz"
  return formatter.string(from: date)
}

private func deadlineBody(_ milliseconds: Double) -> String {
  String(Int(milliseconds))
}

/// Serves the `?status` request and declines every other URL.
private func statusHandler(
  _ body: String = #"{"status":"disabled"}"#
) -> (URLRequest) throws -> (Data, HTTPURLResponse) {
  { request in
    guard request.url?.query?.contains("status") == true else {
      throw MockURLSession.Mismatch.declined
    }
    let url = request.url ?? disableTimerBaseURL
    return (Data(body.utf8), try #require(disableTimerResponse(url: url)))
  }
}

/// Serves the static timer file and declines every other URL.
private func timerHandler(
  body: String,
  statusCode: Int = 200,
  date: Date? = nil
) -> (URLRequest) throws -> (Data, HTTPURLResponse) {
  { request in
    guard request.url?.path.hasSuffix("/custom_disable_timer") == true else {
      throw MockURLSession.Mismatch.declined
    }
    let url = request.url ?? disableTimerBaseURL
    let response = try #require(
      disableTimerResponse(url: url, statusCode: statusCode, date: date))
    return (Data(body.utf8), response)
  }
}

@Suite("PiholeV5 disable timer")
@MainActor
final class PiholeV5DisableTimerTests {
  private let mockSession = MockURLSession()

  private func makeService(
    baseURL: URL = disableTimerBaseURL,
    now: @escaping () -> Date = Date.init
  ) -> PiholeV5Service {
    PiholeV5Service(baseURL: baseURL, session: mockSession, apiToken: "test-token", now: now)
  }

  private func expectTimedDisable(
    _ service: PiholeV5Service,
    sourceLocation: SourceLocation = #_sourceLocation
  ) async throws {
    let status = try await service.checkStatus()
    guard case .disabled(.remaining(let remaining)) = status else {
      Issue.record("expected a timed disable, got \(status)", sourceLocation: sourceLocation)
      return
    }
    #expect(abs(remaining - 90) < 0.001, sourceLocation: sourceLocation)
  }

  @Test("A future deadline counts down against the Date header")
  func futureDeadlineUsesServerClock() async throws {
    let headerDate = Date(timeIntervalSince1970: 1_577_836_800)
    let deadline = (headerDate.timeIntervalSince1970 + 90) * 1000
    mockSession.handlers = [
      statusHandler(),
      timerHandler(body: deadlineBody(deadline), date: headerDate)
    ]

    let status = try await makeService().checkStatus()
    guard case .disabled(.remaining(let remaining)) = status else {
      Issue.record("expected a disabled status, got \(status)")
      return
    }
    #expect(abs(remaining - 90) < 0.001)
  }

  @Test("Without a Date header the local clock is used")
  func missingDateHeaderFallsBackToLocalClock() async throws {
    let fixedDate = Date(timeIntervalSince1970: 1_577_836_800)
    let deadline = (fixedDate.timeIntervalSince1970 + 60) * 1000
    mockSession.handlers = [
      statusHandler(),
      timerHandler(body: deadlineBody(deadline))
    ]

    let status = try await makeService(now: { fixedDate }).checkStatus()
    guard case .disabled(.remaining(let remaining)) = status else {
      Issue.record("expected a disabled status, got \(status)")
      return
    }
    #expect(abs(remaining - 60) < 0.001)
  }

  @Test("A deadline just past reports zero during the re-enable grace")
  func pastDeadlineInsideGraceReportsZero() async throws {
    let headerDate = Date(timeIntervalSince1970: 1_577_836_800)
    let deadline = (headerDate.timeIntervalSince1970 - 5) * 1000
    mockSession.handlers = [
      statusHandler(),
      timerHandler(body: deadlineBody(deadline), date: headerDate)
    ]

    #expect(try await makeService().checkStatus() == .disabled(.remaining(0)))
  }

  @Test("A stale deadline reports an unknown timer")
  func staleDeadlineReportsNoCountdown() async throws {
    let headerDate = Date(timeIntervalSince1970: 1_577_836_800)
    let deadline = (headerDate.timeIntervalSince1970 - 600) * 1000
    mockSession.handlers = [
      statusHandler(),
      timerHandler(body: deadlineBody(deadline), date: headerDate)
    ]

    #expect(try await makeService().checkStatus() == .disabled(.unknown))
  }

  @Test("A missing timer file reports an unknown timer")
  func missingTimerFileReportsNoCountdown() async throws {
    let headerDate = Date(timeIntervalSince1970: 1_577_836_800)
    let deadline = (headerDate.timeIntervalSince1970 + 90) * 1000
    mockSession.handlers = [
      statusHandler(),
      timerHandler(body: deadlineBody(deadline), statusCode: 404, date: headerDate)
    ]

    #expect(try await makeService().checkStatus() == .disabled(.unknown))
  }

  @Test("The v5.17 splash page is not a deadline")
  func splashPageReportsNoCountdown() async throws {
    mockSession.handlers = [
      statusHandler(),
      timerHandler(body: "<html><body>Pi-hole</body></html>")
    ]

    #expect(try await makeService().checkStatus() == .disabled(.unknown))
  }

  @Test("A timer transport error does not fail the status read")
  func timerTransportErrorReportsNoCountdown() async throws {
    mockSession.handlers = [
      statusHandler(),
      { _ in throw URLError(.timedOut) }
    ]

    #expect(try await makeService().checkStatus() == .disabled(.unknown))
    #expect(mockSession.requests.count == 2)
  }

  @Test("Task cancellation from the timer read propagates")
  func timerCancellationPropagates() async throws {
    mockSession.handlers = [
      statusHandler(),
      { _ in throw CancellationError() }
    ]

    await #expect(throws: CancellationError.self) {
      try await makeService().checkStatus()
    }
  }

  @Test(
    "Non-integer timer bodies report an unknown timer",
    arguments: ["inf", "1e100", "9.2233720368548E+21", "1765370000000.5"]
  )
  func nonIntegerTimerBodyReportsNoCountdown(body: String) async throws {
    let headerDate = Date(timeIntervalSince1970: 1_577_836_800)
    mockSession.handlers = [
      statusHandler(),
      timerHandler(body: body, date: headerDate)
    ]

    #expect(try await makeService().checkStatus() == .disabled(.unknown))
  }

  @Test("A missing timer file after a deadline reports indefinite")
  func missingFileAfterDeadlineIsIndefinite() async throws {
    let headerDate = Date(timeIntervalSince1970: 1_577_836_800)
    let deadline = (headerDate.timeIntervalSince1970 + 90) * 1000
    mockSession.handlers = [
      statusHandler(),
      timerHandler(body: deadlineBody(deadline), date: headerDate),
      statusHandler(),
      timerHandler(body: "", statusCode: 404, date: headerDate)
    ]
    let service = makeService()

    try await expectTimedDisable(service)
    #expect(try await service.checkStatus() == .disabled(.indefinite))
  }

  @Test("The splash page after a deadline reports indefinite")
  func splashPageAfterDeadlineIsIndefinite() async throws {
    let headerDate = Date(timeIntervalSince1970: 1_577_836_800)
    let deadline = (headerDate.timeIntervalSince1970 + 90) * 1000
    mockSession.handlers = [
      statusHandler(),
      timerHandler(body: deadlineBody(deadline), date: headerDate),
      statusHandler(),
      timerHandler(body: "<html><body>Pi-hole</body></html>", date: headerDate)
    ]
    let service = makeService()

    try await expectTimedDisable(service)
    #expect(try await service.checkStatus() == .disabled(.indefinite))
  }

  @Test("A timer timeout after a deadline reports unknown")
  func timeoutAfterDeadlineIsUnknown() async throws {
    let headerDate = Date(timeIntervalSince1970: 1_577_836_800)
    let deadline = (headerDate.timeIntervalSince1970 + 90) * 1000
    mockSession.handlers = [
      statusHandler(),
      timerHandler(body: deadlineBody(deadline), date: headerDate),
      statusHandler(),
      { _ in throw URLError(.timedOut) },
      statusHandler(),
      timerHandler(body: deadlineBody(deadline), date: headerDate)
    ]
    let service = makeService()

    try await expectTimedDisable(service)
    #expect(try await service.checkStatus() == .disabled(.unknown))

    try await expectTimedDisable(service)
  }

  @Test("A server error after a deadline reports unknown")
  func serverErrorAfterDeadlineIsUnknown() async throws {
    let headerDate = Date(timeIntervalSince1970: 1_577_836_800)
    let deadline = (headerDate.timeIntervalSince1970 + 90) * 1000
    mockSession.handlers = [
      statusHandler(),
      timerHandler(body: deadlineBody(deadline), date: headerDate),
      statusHandler(),
      timerHandler(body: "", statusCode: 503, date: headerDate)
    ]
    let service = makeService()

    try await expectTimedDisable(service)
    #expect(try await service.checkStatus() == .disabled(.unknown))
  }

  @Test(
    "An empty or non-positive timer body after a deadline reports unknown",
    arguments: ["", "0", "-5"]
  )
  func emptyOrZeroBodyAfterDeadlineIsUnknown(body: String) async throws {
    let headerDate = Date(timeIntervalSince1970: 1_577_836_800)
    let deadline = (headerDate.timeIntervalSince1970 + 90) * 1000
    mockSession.handlers = [
      statusHandler(),
      timerHandler(body: deadlineBody(deadline), date: headerDate),
      statusHandler(),
      timerHandler(body: body, date: headerDate)
    ]
    let service = makeService()

    try await expectTimedDisable(service)
    #expect(try await service.checkStatus() == .disabled(.unknown))
  }

  @Test("A stale deadline counts as a read for a later missing file")
  func staleDeadlineCountsAsRead() async throws {
    let headerDate = Date(timeIntervalSince1970: 1_577_836_800)
    let stale = (headerDate.timeIntervalSince1970 - 600) * 1000
    mockSession.handlers = [
      statusHandler(),
      timerHandler(body: deadlineBody(stale), date: headerDate),
      statusHandler(),
      timerHandler(body: "", statusCode: 404, date: headerDate)
    ]
    let service = makeService()

    #expect(try await service.checkStatus() == .disabled(.unknown))
    #expect(try await service.checkStatus() == .disabled(.indefinite))
  }

  @Test("An enabled poll keeps the deadline memory")
  func enabledPollKeepsTheDeadlineMemory() async throws {
    let headerDate = Date(timeIntervalSince1970: 1_577_836_800)
    let deadline = (headerDate.timeIntervalSince1970 + 90) * 1000
    mockSession.handlers = [
      statusHandler(),
      timerHandler(body: deadlineBody(deadline), date: headerDate),
      statusHandler(#"{"status":"enabled"}"#),
      statusHandler(),
      timerHandler(body: "", statusCode: 404, date: headerDate)
    ]
    let service = makeService()

    try await expectTimedDisable(service)
    #expect(try await service.checkStatus() == .enabled)
    #expect(try await service.checkStatus() == .disabled(.indefinite))
  }

  @Test("Enabled blocking skips the timer file")
  func enabledReadsOnlyStatus() async throws {
    mockSession.handlers = [
      statusHandler(#"{"status":"enabled"}"#)
    ]

    #expect(try await makeService().checkStatus() == .enabled)
    #expect(mockSession.requests.count == 1)
    #expect(
      mockSession.requests.allSatisfy { $0.url?.path.hasSuffix("/custom_disable_timer") != true },
      "an enabled server must not get the timer file request")
  }

  @Test(
    "The timer file is read from the server root without the token",
    arguments: [
      ("http://192.168.1.100", "/custom_disable_timer"),
      ("https://example.com/pihole", "/pihole/custom_disable_timer")
    ]
  )
  func timerFileRequestOmitsToken(base: String, expectedPath: String) async throws {
    let baseURL = try #require(URL(string: base))
    mockSession.handlers = [
      statusHandler(),
      timerHandler(body: "0")
    ]

    _ = try await makeService(baseURL: baseURL).checkStatus()

    #expect(mockSession.requests.count == 2)
    let fileRequest = try #require(mockSession.requests.last)
    #expect(fileRequest.url?.path == expectedPath)
    #expect(fileRequest.url?.query == nil, "the timer file must not carry the auth token")
    #expect(fileRequest.httpMethod == HTTPMethod.get.rawValue)
    #expect(fileRequest.cachePolicy == .reloadIgnoringLocalCacheData)
    #expect(fileRequest.timeoutInterval == PiholeV5Service.disableTimerTimeout)
    #expect(PiholeV5Service.disableTimerTimeout == 3)
  }

  @Test("remainingSeconds maps the grace window")
  func remainingSecondsBoundaries() {
    let serverNow = Date(timeIntervalSince1970: 1_600_000_000)
    let nowMilliseconds = serverNow.timeIntervalSince1970 * 1000

    #expect(
      PiholeV5Service.remainingSeconds(
        deadlineMilliseconds: nowMilliseconds + 30_000, serverNow: serverNow) == 30)
    #expect(
      PiholeV5Service.remainingSeconds(
        deadlineMilliseconds: nowMilliseconds, serverNow: serverNow) == 0)
    #expect(
      PiholeV5Service.remainingSeconds(
        deadlineMilliseconds: nowMilliseconds - 14_900, serverNow: serverNow) == 0)
    #expect(
      PiholeV5Service.remainingSeconds(
        deadlineMilliseconds: nowMilliseconds - 15_000, serverNow: serverNow) == nil)
  }
}

import Defaults
import Foundation
import HoleberryCoreTestSupport
import Testing

@testable import HoleberryCore

@MainActor
@Suite("Domain unblock recovery")
struct DomainUnblockRecoveryTests {
  private func makeCoordinator(
    service: any DNSControlClient,
    version: PiholeVersion,
    serverID: UUID,
    suite: UserDefaults,
    retrySleep: @escaping @Sendable (Duration) async throws -> Void = { _ in },
    sleep: @escaping (TimeInterval) async throws -> Void = { _ in },
    spawner: any BackgroundTaskSpawning = LiveBackgroundTaskSpawner(),
    now: @escaping () -> Date = Date.init
  ) -> DomainUnblockCoordinator {
    let connection = ServerConnection(client: service)
    let coordinator = DomainUnblockCoordinator(
      serverID: serverID,
      connection: connection,
      store: makeTestTempUnblockStore(suite: suite),
      policy: ConcreteDomainUnblockPolicyFactory().makePolicy(for: .pihole(version)),
      retrySleep: retrySleep,
      sleep: sleep,
      spawner: spawner,
      now: now
    )
    coordinator.start()
    return coordinator
  }

  @Test(
    "Short unblocks retain their full duration after slow adds and recovery",
    arguments: [PiholeVersion.v5, .v6], [false, true]
  )
  func durationStartsAfterConfirmation(version: PiholeVersion, recover: Bool) async throws {
    let session = MockURLSession()
    let serverID = UUID()
    let service = makeService(version, session: session)
    let suite = TestDefaults.makeSuite()
    let duration: TimeInterval = 0.01
    // Injected clock: the add confirms one second after the request started, so
    // the test proves the duration starts at confirmation, without real time.
    var clock = Date(timeIntervalSince1970: 1_000_000)
    var marker: String?
    var confirmedAt: Date?
    var expiryDelay: TimeInterval?
    var expire: CheckedContinuation<Void, Never>?
    var deletes = 0
    session.asyncHandler = { request in
      let isV5 = version == .v5
      let items = URLComponents(url: request.url!, resolvingAgainstBaseURL: false)?.queryItems ?? []
      if request.httpMethod == "DELETE" || items.contains(where: { $0.name == "sub" }) {
        deletes += 1
        return reply(isV5 ? #"{"success":true}"# : "", request: request, status: isV5 ? 200 : 204)
      }
      if request.httpMethod == "POST" {
        if isV5 {
          let form = String(data: request.httpBody!, encoding: .utf8)!
          marker = String(form.dropFirst("comment=".count)).removingPercentEncoding
        } else {
          let body = try JSONSerialization.jsonObject(with: request.httpBody!) as! [String: String]
          marker = body["comment"]
        }
        // A real add confirms late; the unblock duration may only start here.
        if recover { throw URLError(.timedOut) }
        clock = clock.addingTimeInterval(1)
        confirmedAt = clock
        let body =
          isV5
          ? #"{"success":true,"message":"Added example.com"}"#
          : #"{"processed":{"success":[{"item":"example.com"}],"errors":[]}}"#
        return reply(body, request: request, status: isV5 ? 200 : 201)
      }
      if marker != nil {
        // A recovery lookup also must not consume the unblock duration.
        clock = clock.addingTimeInterval(1)
        confirmedAt = clock
      }
      return reply(listBody(version, marker: marker), request: request)
    }
    let tasks = TrackingTaskSpawner()
    let coordinator = makeCoordinator(
      service: service, version: version, serverID: serverID, suite: suite, retrySleep: { _ in },
      sleep: { remaining in
        expiryDelay = remaining
        await withCheckedContinuation { expire = $0 }
      },
      spawner: tasks,
      now: { clock })
    #expect(try await coordinator.unblockDomain("example.com", duration: duration) == .added)
    let record = try #require(Defaults[.tempUnblocks(for: serverID, suite: suite)].first)
    let confirmation = try #require(confirmedAt)
    #expect(record.startDateUTC >= confirmation)
    #expect(record.startDateUTC.addingTimeInterval(record.durationSeconds) >= confirmation.addingTimeInterval(duration))
    #expect(record.durationSeconds == duration)
    await waitUntil { expire != nil }
    #expect(expiryDelay != nil)
    #expect(deletes == 0)
    expire?.resume()
    await tasks.waitUntilIdle()
    #expect(deletes == 1 && Defaults[.tempUnblocks(for: serverID, suite: suite)].isEmpty)
    withExtendedLifetime(coordinator) {}
  }

  @Test("Lost add responses are recovered with one ownership lookup", arguments: [PiholeVersion.v5, .v6])
  func lostResponse(version: PiholeVersion) async throws {
    let session = MockURLSession()
    let serverID = UUID()
    let service = makeService(version, session: session)
    let suite = TestDefaults.makeSuite()
    var marker: String?
    var adds = 0
    var deletes = 0
    var recoveryReads = 0
    session.asyncHandler = { request in
      let isV5 = version == .v5
      let items = URLComponents(url: request.url!, resolvingAgainstBaseURL: false)?.queryItems ?? []
      if request.httpMethod == "DELETE" || items.contains(where: { $0.name == "sub" }) {
        deletes += 1
        marker = nil
        return reply(isV5 ? #"{"success":true}"# : "", request: request, status: isV5 ? 200 : 204)
      }
      if request.httpMethod == "POST" {
        adds += 1
        #expect(Defaults[.tempUnblocks(for: serverID, suite: suite)].isEmpty)
        if isV5 {
          #expect(request.value(forHTTPHeaderField: "Content-Type") == "application/x-www-form-urlencoded")
          let form = String(data: request.httpBody!, encoding: .utf8)!
          marker = String(form.dropFirst("comment=".count)).removingPercentEncoding
        } else {
          let body = try JSONSerialization.jsonObject(with: request.httpBody!) as! [String: String]
          marker = body["comment"]
        }
        throw URLError(.timedOut)
      }
      if marker != nil { recoveryReads += 1 }
      return reply(listBody(version, marker: marker), request: request)
    }
    let sleeper = SleepRecorder()
    defer { sleeper.cancelAll() }
    let tasks = TrackingTaskSpawner()
    let coordinator = makeCoordinator(
      service: service, version: version, serverID: serverID, suite: suite, retrySleep: { _ in },
      sleep: { try await sleeper.sleep($0) },
      spawner: tasks)
    let outcome = try await coordinator.unblockDomain("Example.COM", duration: 300)
    #expect(outcome == .added)
    #expect(adds == 1, "Recover the committed insert without sending another mutation")
    let record = try #require(Defaults[.tempUnblocks(for: serverID, suite: suite)].first)
    #expect(record.domain == "example.com")
    #expect(recoveryReads == 1)
    #expect(record.uuid == marker)
    await sleeper.nextSleep().resume()
    await tasks.waitUntilIdle()
    #expect(deletes == 1 && Defaults[.tempUnblocks(for: serverID, suite: suite)].isEmpty)
    #expect(Defaults[.tempUnblocks(for: serverID, suite: suite)].isEmpty)
    withExtendedLifetime(coordinator) {}
  }

  @Test("An unsuccessful recovery preserves the original error", arguments: ["absent", "manual", "offline"])
  func failedRecovery(result: String) async throws {
    let mock = MockPiholeAPI()
    mock.addDomainStub = .failure(ServerError.network("response lost"))
    switch result {
    case "manual":
      mock.getDomainStub = .success(DomainEntry(id: 1, domain: "example.com", type: 0, comment: "manual"))
    case "offline":
      mock.getDomainStub = .failure(ServerError.network("lookup failed"))
    default:
      mock.getDomainStub = .success(nil)
    }
    let suite = TestDefaults.makeSuite()
    let coordinator = makeCoordinator(
      service: mock, version: .v6, serverID: mock.id, suite: suite, retrySleep: { _ in },
      sleep: { _ in
        Issue.record("An unsuccessful recovery must not create an expiry timer")
      })
    await #expect(throws: ServerError.network("response lost")) {
      try await coordinator.unblockDomain("example.com", duration: 300)
    }
    #expect(mock.addDomainCallCount == 3)
    #expect(mock.getDomainCallCount == 3)
    #expect(Set(mock.addDomainComments.compactMap { $0 }).count == 1)
    #expect(mock.deleteDomainCallCount == 0)
    #expect(Defaults[.tempUnblocks(for: mock.id, suite: suite)].isEmpty)
  }

  @Test("A confirmed add does not need a recovery lookup")
  func confirmedAdd() async throws {
    let mock = MockPiholeAPI()
    let suite = TestDefaults.makeSuite()
    let sleeper = SleepRecorder()
    defer { sleeper.cancelAll() }
    let coordinator = makeCoordinator(
      service: mock, version: .v6, serverID: mock.id, suite: suite, retrySleep: { _ in },
      sleep: { try await sleeper.sleep($0) })
    #expect(try await coordinator.unblockDomain("example.com", duration: 300) == .added)
    #expect(mock.getDomainCallCount == 0)
    #expect(Defaults[.tempUnblocks(for: mock.id, suite: suite)].count == 1)
  }

  @Test(
    "Restart keeps mixed-case and Unicode records", arguments: [PiholeVersion.v5, .v6], ["Example.COM", "bücher.de"])
  func restartIdentity(version: PiholeVersion, domain: String) async throws {
    let session = MockURLSession()
    let serverID = UUID()
    let service = makeService(version, session: session)
    let suite = TestDefaults.makeSuite()
    let identity = domain == "Example.COM" ? "example.com" : "xn--bcher-kva.de"
    let wireDomain = version == .v5 && domain == "bücher.de" ? "b&uuml;cher.de (xn--bcher-kva.de)" : identity
    let now = Date(timeIntervalSince1970: 1_000_000)
    var delay: TimeInterval?
    var deletes = 0
    session.asyncHandler = { request in
      let items = URLComponents(url: request.url!, resolvingAgainstBaseURL: false)?.queryItems ?? []
      if request.httpMethod == "DELETE" || items.contains(where: { $0.name == "sub" }) {
        deletes += 1
        if version == .v5 {
          #expect(items.first(where: { $0.name == "sub" })?.value == identity)
        } else {
          #expect(request.url?.path == "/api/domains/allow/exact/\(identity)")
        }
        return reply(version == .v5 ? #"{"success":true}"# : "", request: request, status: version == .v5 ? 200 : 204)
      }
      return reply(listBody(version, marker: "record", domain: wireDomain), request: request)
    }
    Defaults[.tempUnblocks(for: serverID, suite: suite)] = [
      TempUnblockRecord(
        domain: domain, uuid: "record", startDateUTC: now.addingTimeInterval(-100), durationSeconds: 300)
    ]
    let tasks = TrackingTaskSpawner()
    let coordinator = makeCoordinator(
      service: service, version: version, serverID: serverID, suite: suite, retrySleep: { _ in },
      sleep: { remaining in
        delay = remaining
      },
      spawner: tasks,
      now: { now })
    await tasks.waitUntilIdle()
    #expect(try #require(delay) == 200, "Restart must count from the original start")
    #expect(deletes == 1, "An expired record must be removed exactly once")
    #expect(Defaults[.tempUnblocks(for: serverID, suite: suite)].isEmpty)
    withExtendedLifetime(coordinator) {}
  }

  private func makeService(_ version: PiholeVersion, session: MockURLSession) -> any DNSControlClient {
    let url = URL(string: "http://test.local")!
    if version == .v5 {
      return PiholeV5Service(
        baseURL: url,
        session: session,
        apiToken: "test-token"
      )
    }
    return PiholeV6Service(
      baseURL: url,
      urlSession: session,
      authSession: MockAuthSessionProvider()
    )
  }

  private func reply(_ body: String, request: URLRequest, status: Int = 200) -> (Data, HTTPURLResponse) {
    (Data(body.utf8), HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: nil, headerFields: nil)!)
  }

  private func listBody(_ version: PiholeVersion, marker: String?, domain: String = "example.com") -> String {
    guard let marker else { return version == .v5 ? #"{"data":[]}"# : #"{"domains":[]}"# }
    let row = "{\"id\":1,\"domain\":\"\(domain)\",\"type\":0,\"enabled\":true,\"comment\":\"\(marker)\"}"
    return "{\"\(version == .v5 ? "data" : "domains")\":[\(row)]}"
  }
}

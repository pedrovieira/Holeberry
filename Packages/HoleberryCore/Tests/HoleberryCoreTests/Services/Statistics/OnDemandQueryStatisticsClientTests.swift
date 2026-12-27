import Foundation
import HoleberryCoreTestSupport
import Testing

@testable import HoleberryCore

@MainActor
private struct StatisticsFixture {
  static let serverA = ServerConfig(label: "A", url: "https://a.local", version: .v6)
  static let serverB = ServerConfig(label: "B", url: "https://b.local", version: .v6)

  let serverA: ServerConfig
  let serverB: ServerConfig
  let connections: MockConnectionStore
  let apiA: MockPiholeAPI
  let apiB: MockPiholeAPI
  let factory: MockDNSClientFactory
  let urlSessionFactory: MockURLSessionFactory
  let client: OnDemandQueryStatisticsClient

  init(now: @escaping () -> Date = Date.init) {
    let serverA = Self.serverA
    let serverB = Self.serverB
    let connections = MockConnectionStore()
    connections.servers = [serverA, serverB]
    let apiA = MockPiholeAPI(id: serverA.id, url: serverA.url, version: .v6)
    let apiB = MockPiholeAPI(id: serverB.id, url: serverB.url, version: .v6)
    let factory = MockDNSClientFactory()
    factory.buildClientHandler = { config in
      config.id == serverA.id ? apiA : apiB
    }
    let urlSessionFactory = MockURLSessionFactory()
    self.serverA = serverA
    self.serverB = serverB
    self.connections = connections
    self.apiA = apiA
    self.apiB = apiB
    self.factory = factory
    self.urlSessionFactory = urlSessionFactory
    self.client = OnDemandQueryStatisticsClient(
      connections: connections,
      clientFactory: factory,
      urlSessionFactory: urlSessionFactory,
      now: now
    )
  }
}

@MainActor
@Suite("OnDemandQueryStatisticsClient")
struct OnDemandQueryStatisticsClientTests {
  @Test("An empty scope makes no network calls")
  func emptyScopeDoesNoNetwork() async {
    let fixture = StatisticsFixture()

    let noTarget = await fixture.client.fetchStatistics(scope: .noTarget, detail: .none)
    #expect(noTarget.servers.isEmpty)
    #expect(noTarget.results.isEmpty)
    #expect(noTarget.histories.isEmpty)
    #expect(noTarget.queryIntervals(resolution: .ninetyMinutes) == nil)
    #expect(fixture.factory.buildClientCallCount == 0)
    #expect(fixture.urlSessionFactory.makeSessionCallCount == 0)

    let unknown = await fixture.client.fetchStatistics(scope: .server(UUID()), detail: .none)
    #expect(unknown.servers.isEmpty)
    #expect(unknown.results.isEmpty)
    #expect(unknown.histories.isEmpty)
    #expect(unknown.queryIntervals(resolution: .ninetyMinutes) == nil)
    #expect(fixture.factory.buildClientCallCount == 0)
    #expect(fixture.urlSessionFactory.makeSessionCallCount == 0)
  }

  @Test("The batch selects the scope in saved order")
  func selectsScopeInSavedOrder() async {
    let fixture = StatisticsFixture()

    let all = await fixture.client.fetchStatistics(scope: .all, detail: .none)
    #expect(all.servers.map(\.id) == [fixture.serverA.id, fixture.serverB.id])
    #expect(Set(all.results.keys) == Set([fixture.serverA.id, fixture.serverB.id]))

    let one = await fixture.client.fetchStatistics(scope: .server(fixture.serverB.id), detail: .none)
    #expect(one.servers.map(\.id) == [fixture.serverB.id])
    #expect(Set(one.results.keys) == Set([fixture.serverB.id]))
  }

  @Test("All servers fetch in parallel")
  func fetchesAllServersInParallel() async {
    let fixture = StatisticsFixture()
    let gate = CallGate()
    let summaryA = QuerySummary(totalQueries: 1, totalBlocked: 0)
    let summaryB = QuerySummary(totalQueries: 2, totalBlocked: 1)
    fixture.apiA.getQuerySummaryHandler = {
      await gate.wait()
      return summaryA
    }
    fixture.apiB.getQuerySummaryHandler = {
      await gate.wait()
      return summaryB
    }

    let client = fixture.client
    let task = Task { await client.fetchStatistics(scope: .all, detail: .none) }
    await waitUntil { gate.waitingCount == 2 }
    gate.releaseAll()
    let batch = await task.value

    #expect(batch.results[fixture.serverA.id] == .success(summaryA))
    #expect(batch.results[fixture.serverB.id] == .success(summaryB))
  }

  @Test("A missing credential becomes an empty password")
  func missingCredentialMeansPasswordless() async {
    let server = ServerConfig(label: "A", url: "https://a.local", version: .v6)
    let connections = MockConnectionStore()
    connections.servers = [server]
    let api = MockPiholeAPI(id: server.id, url: server.url, version: .v6)
    let factory = MockDNSClientFactory()
    factory.buildClientStub = api
    let client = OnDemandQueryStatisticsClient(
      connections: connections,
      clientFactory: factory,
      urlSessionFactory: MockURLSessionFactory()
    )

    let batch = await client.fetchStatistics(scope: .all, detail: .none)

    #expect(factory.buildClientLastCredential?.isEmpty == true)
    #expect(batch.results[server.id] == .success(QuerySummary(totalQueries: 0, totalBlocked: 0)))
  }

  @Test("A credential read error falls back to an empty credential")
  func credentialReadErrorFallsBackToEmptyCredential() async {
    let fixture = StatisticsFixture()
    fixture.connections.readCredentialHandler = { id in
      if id == fixture.serverA.id { throw ServerError.unknown("keychain unreadable") }
      return "secret-b"
    }
    var credentials: [UUID: String] = [:]
    fixture.factory.buildClientHandler = { config in
      credentials[config.id] = fixture.factory.buildClientLastCredential ?? "<nil>"
      return config.id == fixture.serverA.id ? fixture.apiA : fixture.apiB
    }

    let batch = await fixture.client.fetchStatistics(scope: .all, detail: .none)

    #expect(credentials[fixture.serverA.id]?.isEmpty == true)
    #expect(credentials[fixture.serverB.id] == "secret-b")
    #expect(batch.results[fixture.serverB.id] == .success(QuerySummary(totalQueries: 0, totalBlocked: 0)))
  }

  @Test("A scoped fetch trusts only that server's host")
  func scopedFetchTrustsOnlyItsOwnHost() async {
    let fixture = StatisticsFixture()

    _ = await fixture.client.fetchStatistics(scope: .server(fixture.serverA.id), detail: .none)

    #expect(fixture.urlSessionFactory.hostHistory == ["a.local"])
  }

  @Test("Each server's session trusts only its own host")
  func eachSessionTrustsOnlyItsOwnHost() async {
    let serverA = ServerConfig(label: "A", url: "https://a.example", version: .v6)
    let serverB = ServerConfig(label: "B", url: "https://b.example", version: .v6)
    let connections = MockConnectionStore()
    connections.servers = [serverA, serverB]
    let urlSessionFactory = MockURLSessionFactory()
    let client = OnDemandQueryStatisticsClient(
      connections: connections,
      clientFactory: MockDNSClientFactory(),
      urlSessionFactory: urlSessionFactory
    )

    _ = await client.fetchStatistics(scope: .all, detail: .none)

    #expect(urlSessionFactory.hostHistory == ["a.example", "b.example"])
  }

  @Test("A bad URL fails only that server")
  func badURLFailsOnlyThatServer() async {
    let fixture = StatisticsFixture()
    fixture.factory.buildClientHandler = { config in
      if config.id == fixture.serverA.id { throw ServerError.invalidServerURL }
      return fixture.apiB
    }

    let batch = await fixture.client.fetchStatistics(scope: .all, detail: .none)

    #expect(batch.results[fixture.serverA.id] == .failure(.invalidServerURL))
    #expect(batch.results[fixture.serverB.id] == .success(QuerySummary(totalQueries: 0, totalBlocked: 0)))
  }

  @Test("Every built client closes, including one whose fetch failed")
  func closesEveryBuiltClient() async {
    let fixture = StatisticsFixture()
    fixture.apiA.getQuerySummaryStub = .failure(ServerError.network("x"))

    let batch = await fixture.client.fetchStatistics(scope: .all, detail: .none)

    #expect(batch.results[fixture.serverA.id] == .failure(.network("x")))
    #expect(batch.results[fixture.serverB.id] == .success(QuerySummary(totalQueries: 0, totalBlocked: 0)))
    #expect(fixture.apiA.closeCallCount == 1)
    #expect(fixture.apiB.closeCallCount == 1)
  }

  @Test("Cancelling the fetch still closes every client uncancelled")
  func closesClientsWhenFetchIsCancelled() async {
    let fixture = StatisticsFixture()
    let gate = CallGate()
    fixture.apiA.getQuerySummaryHandler = {
      await gate.wait()
      return QuerySummary(totalQueries: 1, totalBlocked: 0)
    }
    fixture.apiB.getQuerySummaryHandler = {
      await gate.wait()
      return QuerySummary(totalQueries: 2, totalBlocked: 1)
    }
    var cancelledDuringClose: [UUID: Bool] = [:]
    fixture.apiA.closeHandler = { cancelledDuringClose[fixture.serverA.id] = Task.isCancelled }
    fixture.apiB.closeHandler = { cancelledDuringClose[fixture.serverB.id] = Task.isCancelled }

    let client = fixture.client
    let task = Task { await client.fetchStatistics(scope: .all, detail: .none) }
    await waitUntil { gate.waitingCount == 2 }
    task.cancel()
    gate.releaseAll()
    _ = await task.value

    #expect(fixture.apiA.closeCallCount == 1)
    #expect(fixture.apiB.closeCallCount == 1)
    #expect(cancelledDuringClose[fixture.serverA.id] == false)
    #expect(cancelledDuringClose[fixture.serverB.id] == false)
  }

  @Test("observedAt is stamped before cleanup")
  func observedAtIsStampedBeforeCleanup() async {
    var clock: TimeInterval = 100
    let fixture = StatisticsFixture(now: { Date(timeIntervalSince1970: clock) })
    fixture.apiA.closeHandler = { clock = 200 }
    fixture.apiB.closeHandler = { clock = 200 }

    let batch = await fixture.client.fetchStatistics(scope: .all, detail: .none)

    #expect(batch.observedAt == Date(timeIntervalSince1970: 100))
  }

  @Test("The client builds bare clients, never the decorator")
  func buildsNoDecorator() async {
    let fixture = StatisticsFixture()

    _ = await fixture.client.fetchStatistics(scope: .all, detail: .none)

    #expect(fixture.factory.buildClientCallCount == 2, "the widget builds one bare client per server")
  }

  @Test func widgetClientUsesOnlyReadOnlyClients() async {
    let fixture = StatisticsFixture()

    let build = fixture.client.buildReadClients(for: [fixture.serverA, fixture.serverB])

    #expect(build.failures.isEmpty)
    #expect(build.clients.map { $0.id } == [fixture.serverA.id, fixture.serverB.id])
    for (_, client) in build.clients {
      #expect(client is DNSReadOnlyClient)
      #expect((client as? any DNSControlClient) == nil)
    }

    _ = await fixture.client.fetchStatistics(scope: .all, detail: .none)

    for api in [fixture.apiA, fixture.apiB] {
      #expect(api.getQuerySummaryCallCount == 1)
      #expect(api.closeCallCount == 1)
      #expect(api.setBlockingCallCount == 0)
      #expect(api.refreshBlocklistsCallCount == 0)
      #expect(api.addDomainCallCount == 0)
      #expect(api.deleteDomainCallCount == 0)
      #expect(api.getDomainCallCount == 0)
      #expect(api.getDomainsCallCount == 0)
    }
  }

  @Test("The default size does not request history")
  func historyIsNotRequestedByDefaultSize() async {
    let fixture = StatisticsFixture()

    let batch = await fixture.client.fetchStatistics(scope: .all, detail: .none)

    #expect(fixture.apiA.getQueryCountHistoryCallCount == 0)
    #expect(fixture.apiB.getQueryCountHistoryCallCount == 0)
    #expect(fixture.apiA.getTopBlockedDomainsCallCount == 0)
    #expect(fixture.apiB.getTopBlockedDomainsCallCount == 0)
    #expect(batch.histories.isEmpty)
    #expect(batch.queryIntervals(resolution: .ninetyMinutes) == nil)
  }

  @Test("History follows the summary on the same client")
  func historyFollowsSummary() async {
    let fixture = StatisticsFixture()
    var events: [String] = []
    let slots = [
      QueryCountSlot(
        timestamp: Date(timeIntervalSince1970: 1_704_153_900), duration: 600, totalQueries: 9, totalBlocked: 2)
    ]
    fixture.apiA.getQuerySummaryHandler = {
      events.append("summary")
      return QuerySummary(totalQueries: 10, totalBlocked: 2)
    }
    fixture.apiA.getQueryCountHistoryHandler = {
      events.append("history")
      return slots
    }
    fixture.apiA.closeHandler = { events.append("close") }

    let batch = await fixture.client.fetchStatistics(
      scope: .server(fixture.serverA.id), detail: .history)

    #expect(events == ["summary", "history", "close"])
    #expect(fixture.apiA.getQuerySummaryCallCount == 1)
    #expect(fixture.apiA.getQueryCountHistoryCallCount == 1)
    #expect(fixture.apiA.getTopBlockedDomainsCallCount == 0)
    #expect(fixture.apiB.getTopBlockedDomainsCallCount == 0)
    #expect(fixture.apiA.closeCallCount == 1)
    #expect(batch.histories[fixture.serverA.id] == .success(slots))
  }

  @Test("A failed summary skips history")
  func failedSummarySkipsHistory() async {
    let fixture = StatisticsFixture()
    fixture.apiA.getQuerySummaryStub = .failure(ServerError.network("down"))

    let batch = await fixture.client.fetchStatistics(
      scope: .server(fixture.serverA.id), detail: .history)

    #expect(fixture.apiA.getQueryCountHistoryCallCount == 0)
    #expect(batch.histories[fixture.serverA.id] == nil)
    #expect(batch.results[fixture.serverA.id] == .failure(.network("down")))
  }

  @Test("A history failure keeps the summary")
  func historyFailureKeepsSummary() async {
    let fixture = StatisticsFixture()
    let summary = QuerySummary(totalQueries: 10, totalBlocked: 2)
    fixture.apiA.getQuerySummaryStub = .success(summary)
    fixture.apiA.getQueryCountHistoryStub = .failure(ServerError.network("history down"))

    let batch = await fixture.client.fetchStatistics(
      scope: .server(fixture.serverA.id), detail: .history)

    #expect(batch.results[fixture.serverA.id] == .success(summary))
    #expect(batch.histories[fixture.serverA.id] == .failure(.network("history down")))
    #expect(batch.queryIntervals(resolution: .ninetyMinutes) == nil)
  }

  @Test("Top blocked domains follow the summary on the same client")
  func topBlockedFollowsSummary() async {
    let fixture = StatisticsFixture()
    var events: [String] = []
    let domains = [BlockedDomainCount(domain: "ads.example.com", count: 4)]
    fixture.apiA.getQuerySummaryHandler = {
      events.append("summary")
      return QuerySummary(totalQueries: 10, totalBlocked: 4)
    }
    fixture.apiA.getTopBlockedDomainsHandler = { _ in
      events.append("top")
      return domains
    }
    fixture.apiA.closeHandler = { events.append("close") }

    let batch = await fixture.client.fetchStatistics(
      scope: .server(fixture.serverA.id), detail: .topBlockedDomains(limit: 100))

    #expect(events == ["summary", "top", "close"])
    #expect(fixture.apiA.getTopBlockedDomainsLastLimit == 100)
    #expect(fixture.apiA.getQueryCountHistoryCallCount == 0)
    #expect(batch.histories.isEmpty)
    #expect(batch.topBlockedDomains[fixture.serverA.id] == .success(domains))
  }

  @Test("A top blocked domains failure keeps the summary")
  func topBlockedFailureKeepsSummary() async {
    let fixture = StatisticsFixture()
    let summary = QuerySummary(totalQueries: 10, totalBlocked: 4)
    fixture.apiA.getQuerySummaryStub = .success(summary)
    fixture.apiA.getTopBlockedDomainsStub = .failure(ServerError.network("top down"))

    let batch = await fixture.client.fetchStatistics(
      scope: .server(fixture.serverA.id), detail: .topBlockedDomains(limit: 100))

    #expect(batch.results[fixture.serverA.id] == .success(summary))
    #expect(batch.topBlockedDomains[fixture.serverA.id] == .failure(.network("top down")))
    #expect(fixture.apiA.closeCallCount == 1)
  }

  @Test("A failed summary skips top blocked domains")
  func topBlockedSkippedWhenSummaryFails() async {
    let fixture = StatisticsFixture()
    fixture.apiA.getQuerySummaryStub = .failure(ServerError.network("down"))

    let batch = await fixture.client.fetchStatistics(
      scope: .server(fixture.serverA.id), detail: .topBlockedDomains(limit: 100))

    #expect(fixture.apiA.getTopBlockedDomainsCallCount == 0)
    #expect(batch.topBlockedDomains[fixture.serverA.id] == nil)
    #expect(batch.results[fixture.serverA.id] == .failure(.network("down")))
  }

  @Test("Query intervals need every successful server's history")
  func queryIntervalsNeedEverySuccessfulServer() async {
    let observed = Date(timeIntervalSince1970: 1_704_153_900)
    let fixture = StatisticsFixture(now: { observed })
    let slots = [
      QueryCountSlot(timestamp: observed, duration: 600, totalQueries: 7, totalBlocked: 3)
    ]
    fixture.apiA.getQuerySummaryStub = .success(QuerySummary(totalQueries: 1, totalBlocked: 0))
    fixture.apiA.getQueryCountHistoryStub = .failure(ServerError.network("history down"))
    fixture.apiB.getQuerySummaryStub = .success(QuerySummary(totalQueries: 2, totalBlocked: 1))
    fixture.apiB.getQueryCountHistoryStub = .success(slots)

    let mixed = await fixture.client.fetchStatistics(scope: .all, detail: .history)
    #expect(mixed.queryIntervals(resolution: .ninetyMinutes) == nil)

    fixture.apiA.getQuerySummaryStub = .failure(ServerError.network("summary down"))
    let oneServer = await fixture.client.fetchStatistics(scope: .all, detail: .history)
    #expect(oneServer.results[fixture.serverA.id] == .failure(.network("summary down")))
    #expect(oneServer.results[fixture.serverB.id] == .success(QuerySummary(totalQueries: 2, totalBlocked: 1)))
    #expect(
      oneServer.queryIntervals(resolution: .ninetyMinutes)
        == QueryCountIntervals.make(
          histories: [slots],
          endingAt: observed,
          resolution: .ninetyMinutes
        ))
    #expect(
      oneServer.queryIntervals(resolution: .ninetyMinutes)?.intervals[15]
        == QueryCountIntervals.Interval(totalQueries: 7, totalBlocked: 3))
  }

  @Test("Query intervals add every successful server's history")
  func queryIntervalsSumBothServers() async throws {
    let observed = Date(timeIntervalSince1970: 1_704_153_900)
    let fixture = StatisticsFixture(now: { observed })
    let slotsA = [
      QueryCountSlot(
        timestamp: observed.addingTimeInterval(-10_800), duration: 600, totalQueries: 5, totalBlocked: 1),
      QueryCountSlot(timestamp: observed, duration: 600, totalQueries: 7, totalBlocked: 3)
    ]
    let slotsB = [
      QueryCountSlot(timestamp: observed, duration: 600, totalQueries: 11, totalBlocked: 5),
      QueryCountSlot(
        timestamp: observed.addingTimeInterval(-5_400), duration: 600, totalQueries: 13, totalBlocked: 2)
    ]
    fixture.apiA.getQuerySummaryStub = .success(QuerySummary(totalQueries: 12, totalBlocked: 4))
    fixture.apiA.getQueryCountHistoryStub = .success(slotsA)
    fixture.apiB.getQuerySummaryStub = .success(QuerySummary(totalQueries: 24, totalBlocked: 7))
    fixture.apiB.getQueryCountHistoryStub = .success(slotsB)

    let batch = await fixture.client.fetchStatistics(scope: .all, detail: .history)

    let intervals = try #require(batch.queryIntervals(resolution: .ninetyMinutes))
    #expect(intervals.intervals.count == 16)
    #expect(
      intervals.intervals.last == QueryCountIntervals.Interval(totalQueries: 18, totalBlocked: 8))
    #expect(intervals.intervals.reduce(0) { $0 + $1.totalQueries } == 36)
    #expect(intervals.intervals.reduce(0) { $0 + $1.totalBlocked } == 11)
  }

  @Test("Query intervals use the requested resolution")
  func queryIntervalsUseRequestedResolution() async throws {
    let observed = Date(timeIntervalSince1970: 1_704_153_900)
    let fixture = StatisticsFixture(now: { observed })
    let slots = [
      QueryCountSlot(timestamp: observed, duration: 600, totalQueries: 7, totalBlocked: 3)
    ]
    fixture.apiA.getQuerySummaryStub = .success(QuerySummary(totalQueries: 7, totalBlocked: 3))
    fixture.apiA.getQueryCountHistoryStub = .success(slots)

    let batch = await fixture.client.fetchStatistics(
      scope: .server(fixture.serverA.id), detail: .history)

    let intervals = try #require(batch.queryIntervals(resolution: .hourly))
    #expect(intervals.resolution == .hourly)
    #expect(intervals.intervals.count == 24)
    #expect(intervals.intervals[23] == QueryCountIntervals.Interval(totalQueries: 7, totalBlocked: 3))
  }
}

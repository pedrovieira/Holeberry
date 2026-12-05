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

    let noTarget = await fixture.client.fetchStatistics(scope: .noTarget)
    #expect(noTarget.servers.isEmpty)
    #expect(noTarget.results.isEmpty)
    #expect(fixture.factory.buildClientCallCount == 0)
    #expect(fixture.urlSessionFactory.makeSessionCallCount == 0)

    let unknown = await fixture.client.fetchStatistics(scope: .server(UUID()))
    #expect(unknown.servers.isEmpty)
    #expect(unknown.results.isEmpty)
    #expect(fixture.factory.buildClientCallCount == 0)
    #expect(fixture.urlSessionFactory.makeSessionCallCount == 0)
  }

  @Test("The batch selects the scope in saved order")
  func selectsScopeInSavedOrder() async {
    let fixture = StatisticsFixture()

    let all = await fixture.client.fetchStatistics(scope: .all)
    #expect(all.servers.map(\.id) == [fixture.serverA.id, fixture.serverB.id])
    #expect(Set(all.results.keys) == Set([fixture.serverA.id, fixture.serverB.id]))

    let one = await fixture.client.fetchStatistics(scope: .server(fixture.serverB.id))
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
    let task = Task { await client.fetchStatistics(scope: .all) }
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

    let batch = await client.fetchStatistics(scope: .all)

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

    let batch = await fixture.client.fetchStatistics(scope: .all)

    #expect(credentials[fixture.serverA.id]?.isEmpty == true)
    #expect(credentials[fixture.serverB.id] == "secret-b")
    #expect(batch.results[fixture.serverB.id] == .success(QuerySummary(totalQueries: 0, totalBlocked: 0)))
  }

  @Test("A scoped fetch trusts only that server's host")
  func scopedFetchTrustsOnlyItsOwnHost() async {
    let fixture = StatisticsFixture()

    _ = await fixture.client.fetchStatistics(scope: .server(fixture.serverA.id))

    #expect(fixture.urlSessionFactory.trustedHostsHistory == [["a.local"]])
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

    _ = await client.fetchStatistics(scope: .all)

    #expect(urlSessionFactory.trustedHostsHistory == [["a.example"], ["b.example"]])
  }

  @Test("A bad URL fails only that server")
  func badURLFailsOnlyThatServer() async {
    let fixture = StatisticsFixture()
    fixture.factory.buildClientHandler = { config in
      if config.id == fixture.serverA.id { throw ServerError.invalidServerURL }
      return fixture.apiB
    }

    let batch = await fixture.client.fetchStatistics(scope: .all)

    #expect(batch.results[fixture.serverA.id] == .failure(.invalidServerURL))
    #expect(batch.results[fixture.serverB.id] == .success(QuerySummary(totalQueries: 0, totalBlocked: 0)))
  }

  @Test("Every built client closes, including one whose fetch failed")
  func closesEveryBuiltClient() async {
    let fixture = StatisticsFixture()
    fixture.apiA.getQuerySummaryStub = .failure(ServerError.network("x"))

    let batch = await fixture.client.fetchStatistics(scope: .all)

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
    let task = Task { await client.fetchStatistics(scope: .all) }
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

    let batch = await fixture.client.fetchStatistics(scope: .all)

    #expect(batch.observedAt == Date(timeIntervalSince1970: 100))
  }

  @Test("The client builds bare clients, never the decorator")
  func buildsNoDecorator() async {
    let fixture = StatisticsFixture()

    _ = await fixture.client.fetchStatistics(scope: .all)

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

    _ = await fixture.client.fetchStatistics(scope: .all)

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
}

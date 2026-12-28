import Foundation
import HoleberryCoreTestSupport
import Testing

@testable import HoleberryCore

@MainActor
@Suite("ServerOperator")
struct ServerOperatorTests {
  private let serviceA = MockPiholeAPI(
    id: UUID(), url: "http://a.local", version: .v6)
  private let serviceB = MockPiholeAPI(
    id: UUID(), url: "http://b.local", version: .v6)
  private let factory = MockDNSClientFactory()
  private let storage = MockConnectionStore()

  /// Creates a started stack backed by both mock services.
  private func makeStackWithTwoServers() -> ServerStack {
    storage.servers = [
      ServerConfig(id: serviceA.id, label: "Server A", url: "http://a.local", version: .v6),
      ServerConfig(id: serviceB.id, label: "Server B", url: "http://b.local", version: .v6)
    ]
    factory.buildClientHandler = { config in
      config.id == self.serviceA.id ? self.serviceA : self.serviceB
    }
    return makeServerStack(connections: storage, clientFactory: factory)
  }

  private func makeStack(configs: [ServerConfig]) -> ServerStack {
    storage.servers = configs
    return makeServerStack(connections: storage, clientFactory: factory)
  }

  // MARK: - Scope contract

  @Test("Selected reads never contact the other server")
  func selectedServer() async throws {
    serviceA.getQuerySummaryStub = .success(QuerySummary(totalQueries: 100, totalBlocked: 20))
    let stack = makeStackWithTwoServers()
    let statuses = await stack.operations.getBlockingStatus(scope: .server(serviceA.id))
    let summaries = await stack.operations.getQuerySummary(scope: .server(serviceA.id))

    #expect(Set(statuses.keys) == [serviceA.id])
    #expect(try statuses[serviceA.id]?.get() == .enabled)
    #expect(try summaries[serviceA.id]?.get().totalQueries == 100)
    #expect(try summaries[serviceA.id]?.get().totalBlocked == 20)
    #expect(serviceB.checkStatusCallCount == 0)
    #expect(serviceB.getQuerySummaryCallCount == 0)
  }

  @Test("Missing selected UUID fails each operation without falling back")
  func missingServer() async {
    let stack = makeStackWithTwoServers()
    let missing = UUID()
    let statuses = await stack.operations.getBlockingStatus(scope: .server(missing))
    let summaries = await stack.operations.getQuerySummary(scope: .server(missing))

    #expect(statuses[missing] == .failure(.unknown("Server not found")))
    if case .failure(.unknown("Server not found")) = summaries[missing] {
    } else {
      Issue.record("Missing summary target must fail")
    }
    #expect(statuses.count == 1)
    #expect(summaries.count == 1)
    #expect(serviceA.checkStatusCallCount + serviceB.checkStatusCallCount == 0)
    #expect(serviceA.getQuerySummaryCallCount + serviceB.getQuerySummaryCallCount == 0)
  }

  @Test("All-server reads retain independent results and exact errors")
  func mixedResults() async throws {
    serviceB.checkStatusStub = .failure(ServerError.tlsUntrusted)
    serviceB.getQuerySummaryStub = .failure(ServerError.decoding("bad summary"))
    let stack = makeStackWithTwoServers()
    let operations: any ServerOperating = stack.operations

    let statuses = await operations.getBlockingStatus(scope: .all)
    let summaries = await operations.getQuerySummary(scope: .all)

    #expect(try statuses[serviceA.id]?.get() == .enabled)
    #expect(statuses[serviceB.id] == .failure(.tlsUntrusted))
    #expect(try summaries[serviceA.id]?.get().totalQueries == 0)
    if case .failure(.decoding("bad summary")) = summaries[serviceB.id] {
    } else {
      Issue.record("Summary error was lost")
    }
  }

  @Test("Empty all-server requests return no results")
  func emptyServers() async {
    let stack = makeStack(configs: [])

    #expect(await stack.operations.getBlockingStatus(scope: .all).isEmpty)
    #expect(await stack.operations.getQuerySummary(scope: .all).isEmpty)
  }

  @Test("A no-target scope contacts no configured service")
  func noTargetScope() async {
    let stack = makeStackWithTwoServers()

    let statuses = await stack.operations.getBlockingStatus(scope: .noTarget)
    let summaries = await stack.operations.getQuerySummary(scope: .noTarget)

    #expect(statuses.isEmpty)
    #expect(summaries.isEmpty)
    #expect(serviceA.checkStatusCallCount + serviceB.checkStatusCallCount == 0)
    #expect(serviceA.getQuerySummaryCallCount + serviceB.getQuerySummaryCallCount == 0)
  }

  @Test("Real and mock readers honor the same scope contract", arguments: [false, true])
  func scopedReaderContract(queuedSummaries: Bool) async throws {
    serviceA.getQuerySummaryStub = .success(QuerySummary(totalQueries: 100, totalBlocked: 20))
    serviceB.checkStatusStub = .failure(ServerError.tlsUntrusted)
    serviceB.getQuerySummaryStub = .failure(ServerError.decoding("bad summary"))
    let stack = makeStackWithTwoServers()
    let real = stack.operations
    let mock = MockServerOperator()
    mock.servers = real.servers
    mock.getBlockingStatusStub = [serviceA.id: .success(.enabled), serviceB.id: .failure(.tlsUntrusted)]
    let summaries: [UUID: Result<QuerySummary, ServerError>] = [
      serviceA.id: .success(QuerySummary(totalQueries: 100, totalBlocked: 20)),
      serviceB.id: .failure(.decoding("bad summary"))
    ]
    if queuedSummaries {
      mock.getQuerySummaryResponses = [summaries, summaries, summaries, summaries, summaries]
    } else {
      mock.getQuerySummaryStub = summaries
    }
    let missing = UUID()
    for reader: any ServerOperating in [real, mock] {
      let selectedStatus = await reader.getBlockingStatus(scope: .server(serviceA.id))
      let selectedSummary = await reader.getQuerySummary(scope: .server(serviceA.id))
      #expect(Set(selectedStatus.keys) == [serviceA.id])
      #expect(Set(selectedSummary.keys) == [serviceA.id])
      #expect(try selectedStatus[serviceA.id]?.get() == .enabled)
      #expect(try selectedSummary[serviceA.id]?.get().totalQueries == 100)

      let unknownStatus = await reader.getBlockingStatus(scope: .server(missing))
      let unknownSummary = await reader.getQuerySummary(scope: .server(missing))
      #expect(Set(unknownStatus.keys) == [missing])
      #expect(Set(unknownSummary.keys) == [missing])
      #expect(unknownStatus[missing] == .failure(.unknown("Server not found")))
      if case .failure(.unknown("Server not found")) = unknownSummary[missing] {
      } else {
        Issue.record("Unknown summary target must fail")
      }

      let noTargetStatus = await reader.getBlockingStatus(scope: .noTarget)
      let noTargetSummary = await reader.getQuerySummary(scope: .noTarget)
      #expect(noTargetStatus.isEmpty)
      #expect(noTargetSummary.isEmpty)

      let allStatus = await reader.getBlockingStatus(scope: .all)
      let allSummary = await reader.getQuerySummary(scope: .all)
      #expect(Set(allStatus.keys) == [serviceA.id, serviceB.id])
      #expect(Set(allSummary.keys) == [serviceA.id, serviceB.id])
      #expect(allStatus[serviceB.id] == .failure(.tlsUntrusted))
      if case .failure(.decoding("bad summary")) = allSummary[serviceB.id] {
      } else {
        Issue.record("Summary failure must be preserved")
      }
    }

    // Keep the old responses to expose stale stub entries after configuration changes.
    stack.lifecycle.deleteServer(id: serviceB.id)
    mock.servers = real.servers
    for reader: any ServerOperating in [real, mock] {
      let status = await reader.getBlockingStatus(scope: .all)
      let summary = await reader.getQuerySummary(scope: .all)
      #expect(Set(status.keys) == [serviceA.id])
      #expect(Set(summary.keys) == [serviceA.id])
    }

    stack.lifecycle.deleteServer(id: serviceA.id)
    mock.servers = []
    for reader: any ServerOperating in [real, mock] {
      #expect(await reader.getBlockingStatus(scope: .all).isEmpty)
      #expect(await reader.getQuerySummary(scope: .all).isEmpty)
    }
  }

  // MARK: - Blocking scope

  @Test("setBlocking respects the selected scope")
  func setBlockingRespectsScope() async {
    let stack = makeStackWithTwoServers()

    let results = await stack.operations.setBlocking(
      enabled: true, duration: 60, scope: .server(serviceB.id))

    #expect(Set(results.keys) == [serviceB.id])
    #expect(results[serviceB.id] == true)
    #expect(serviceA.setBlockingCallCount == 0)
    #expect(serviceB.setBlockingCallCount == 1)
    #expect(serviceB.setBlockingLastEnabled == true)
    #expect(serviceB.setBlockingLastDuration == 60)
  }

  @Test("refreshBlocklists respects the selected scope")
  func refreshBlocklistsRespectsScope() async {
    let stack = makeStackWithTwoServers()

    let results = await stack.operations.refreshBlocklists(scope: .server(serviceB.id))

    #expect(Set(results.keys) == [serviceB.id])
    #expect(serviceA.refreshBlocklistsCallCount == 0)
    #expect(serviceB.refreshBlocklistsCallCount == 1)
  }

  @Test("An unknown blocking target fails without calling any server")
  func setBlockingUnknownServerReturnsFalse() async {
    let stack = makeStackWithTwoServers()
    let unknown = UUID()

    let results = await stack.operations.setBlocking(
      enabled: true, duration: nil, scope: .server(unknown))

    #expect(results == [unknown: false])
    #expect(serviceA.setBlockingCallCount + serviceB.setBlockingCallCount == 0)
  }

  // MARK: - Health

  @Test("checkServer reports missingCredential when no credential is stored")
  func checkServerReportsMissingCredentialWhenNoneStored() async {
    let config = ServerConfig(label: "Test", url: "http://test.com", version: .v6)
    storage.servers = [config]
    let failingService = MockPiholeAPI(id: config.id, url: config.url, version: .v6)
    failingService.checkStatusStub = .failure(ServerError.invalidCredentials)
    factory.buildClientStub = failingService
    let stack = makeServerStack(connections: storage, clientFactory: factory)

    let result = await stack.operations.checkServer(id: config.id)

    #expect(result == .failure(.missingCredential))
  }

  @Test("checkServer keeps invalidCredentials when a credential is stored")
  func checkServerKeepsInvalidCredentialsWhenStored() async {
    let config = ServerConfig(label: "Test", url: "http://test.com", version: .v6)
    storage.servers = [config]
    storage.credentials[config.id] = "old-password"
    let failingService = MockPiholeAPI(id: config.id, url: config.url, version: .v6)
    failingService.checkStatusStub = .failure(ServerError.invalidCredentials)
    factory.buildClientStub = failingService
    let stack = makeServerStack(connections: storage, clientFactory: factory)

    let result = await stack.operations.checkServer(id: config.id)

    #expect(result == .failure(.invalidCredentials))
  }

  // MARK: - Gravity

  @Test("refreshBlocklists asks all servers and skips the unsupported ones")
  func refreshBlocklistsSkipsUnsupported() async throws {
    let v5Service = MockPiholeAPI(version: .v5)
    let v6Service = MockPiholeAPI(version: .v6)
    factory.buildClientHandler = { config in
      config.version == .v5 ? v5Service : v6Service
    }
    let detector = MockPiholeVersionDetector()
    let stack = makeServerStack(connections: storage, clientFactory: factory, versionDetector: detector)

    detector.detectStub = .success(.v5)
    try await stack.lifecycle.addServer(label: "Old", url: "http://v5.local", credential: "a")
    detector.detectStub = .success(.v6)
    try await stack.lifecycle.addServer(label: "New", url: "http://v6.local", credential: "b")

    let v6ID = try #require(stack.registry.servers.first { $0.version == .v6 }?.id)
    v5Service.refreshBlocklistsStub = .failure(
      ServerError.unsupported("Gravity updates via API are not supported by Pi-hole v5")
    )
    v6Service.refreshBlocklistsStub = .success(())

    let results = await stack.operations.refreshBlocklists(scope: .all)

    #expect(results.count == 1)
    guard case .success = results[v6ID] else {
      Issue.record("expected success, got \(String(describing: results[v6ID]))")
      return
    }
    #expect(v5Service.refreshBlocklistsCallCount == 1, "v5 must be asked before being skipped")
    #expect(v6Service.refreshBlocklistsCallCount == 1)
  }

  @Test("refreshBlocklists aggregates failures")
  func refreshBlocklistsAggregatesFailures() async throws {
    let service = MockPiholeAPI()
    factory.buildClientStub = service
    let stack = makeServerStack(connections: storage, clientFactory: factory)

    try await stack.lifecycle.addServer(label: "New", url: "http://v6.local", credential: "b")
    let v6ID = try #require(stack.registry.servers.first?.id)
    service.refreshBlocklistsStub = .failure(ServerError.network("down"))

    let results = await stack.operations.refreshBlocklists(scope: .all)

    guard case .failure(let error) = results[v6ID] else {
      Issue.record("expected failure, got \(String(describing: results[v6ID]))")
      return
    }
    #expect(error == .network("down"))
    #expect(service.refreshBlocklistsCallCount == 1)
  }

  // MARK: - Recent blocked

  @Test("Recent blocked results keep a failed server visible")
  func recentBlockedResultsKeepFailedServerVisible() async {
    let ads = BlockedDomain(
      domain: "ads.com", timestamp: Date(), fromClientIp: "1.1.1.1")
    serviceA.getRecentBlockedStub = .success([ads])
    serviceB.getRecentBlockedStub = .failure(ServerError.network("down"))
    let stack = makeStackWithTwoServers()
    let interval = DateInterval(start: Date().addingTimeInterval(-3600), end: Date())

    let results = await stack.operations.getRecentBlockedResults(
      forClientIp: nil, interval: interval, scope: .all)

    #expect(results[serviceA.id] == .success([ads]))
    #expect(results[serviceB.id] == .failure(.network("down")))
  }

  @Test("Recent blocked results for one server read that server only")
  func recentBlockedResultsReadSelectedServerOnly() async {
    let ads = BlockedDomain(
      domain: "ads.com", timestamp: Date(), fromClientIp: "1.1.1.1")
    serviceA.getRecentBlockedStub = .success([ads])
    let stack = makeStackWithTwoServers()
    let interval = DateInterval(start: Date().addingTimeInterval(-3600), end: Date())

    let results = await stack.operations.getRecentBlockedResults(
      forClientIp: nil, interval: interval, scope: .server(serviceA.id))

    #expect(Array(results.keys) == [serviceA.id])
    #expect(serviceB.getRecentBlockedCallCount == 0)
  }

  @Test("The merged recent blocked list still skips a failed server")
  func mergedRecentBlockedStillSkipsFailedServer() async throws {
    let ads = BlockedDomain(
      domain: "ads.com", timestamp: Date(), fromClientIp: "1.1.1.1")
    serviceA.getRecentBlockedStub = .success([ads])
    serviceB.getRecentBlockedStub = .failure(ServerError.network("down"))
    let stack = makeStackWithTwoServers()
    let interval = DateInterval(start: Date().addingTimeInterval(-3600), end: Date())

    let merged = try await stack.operations.getRecentBlocked(forClientIp: nil, interval: interval)

    #expect(merged == [ads])
  }

  @Test("getRecentBlocked deduplicates by domain")
  func getRecentBlockedDeduplicates() async throws {
    let date = Date()
    serviceA.getRecentBlockedStub = .success([
      BlockedDomain(domain: "ads.com", timestamp: date, fromClientIp: "1.1.1.1"),
      BlockedDomain(domain: "tracker.net", timestamp: date.addingTimeInterval(-10), fromClientIp: "1.1.1.1")
    ])
    serviceB.getRecentBlockedStub = .success([
      BlockedDomain(domain: "ads.com", timestamp: date.addingTimeInterval(-5), fromClientIp: "2.2.2.2"),
      BlockedDomain(domain: "malware.net", timestamp: date, fromClientIp: "2.2.2.2")
    ])

    let stack = makeStackWithTwoServers()
    let interval = DateInterval(start: date.addingTimeInterval(-3600), end: date)
    let deduped = try await stack.operations.getRecentBlocked(forClientIp: nil, interval: interval)

    #expect(deduped.count == 3)
    #expect(deduped.contains { $0.domain == "ads.com" })
    #expect(deduped.contains { $0.domain == "tracker.net" })
    #expect(deduped.contains { $0.domain == "malware.net" })
    let ads = try #require(deduped.first { $0.domain == "ads.com" })
    #expect(ads.count == 2)
    #expect(ads.timestamp == date)
    #expect(ads.fromClientIp == "1.1.1.1")
  }

  @Test("getRecentBlocked rethrows cancellation instead of returning an empty list")
  func getRecentBlockedPropagatesCancellation() async {
    serviceA.getRecentBlockedStub = .failure(CancellationError())
    let stack = makeStackWithTwoServers()
    let interval = DateInterval(start: Date().addingTimeInterval(-3600), end: Date())

    await #expect(throws: CancellationError.self) {
      try await stack.operations.getRecentBlocked(forClientIp: nil, interval: interval)
    }
  }

  // MARK: - Display labels

  @Test("Uses the requested server's saved label", arguments: ["Kitchen", " Kitchen ", "https://Kitchen"])
  func savedLabel(label: String) {
    let server = ServerConfig(label: label, url: "http://192.168.1.20", version: .v6)
    let stack = makeStack(configs: [
      ServerConfig(label: "Other", url: "http://other.local", version: .v5),
      server
    ])

    #expect(stack.operations.displayLabel(for: server.id) == label)
  }

  @Test("Uses the hostname when the label is missing or blank", arguments: [nil, "", " \t\n"] as [String?])
  func missingLabel(label: String?) {
    let server = ServerConfig(label: label, url: "http://192.168.1.20", version: .v6)
    let stack = makeStack(configs: [server])

    #expect(stack.operations.displayLabel(for: server.id) == "192.168.1.20")
  }

  @Test(
    "URL display names use only the hostname",
    arguments: [
      ("http://192.168.1.20", "192.168.1.20"),
      ("https://pi.hole:8443/admin/", "pi.hole"),
      ("HTTP://pi.hole", "pi.hole"),
      ("HTTPS://pi.hole", "pi.hole"),
      ("pi.hole:8080", "pi.hole:8080"),
      ("http://[::1]:8080/admin/", "[::1]"),
      ("https://pi.hole/a%20b?next=http://other#part", "pi.hole"),
      ("http://[invalid", "http://[invalid"),
      ("http:///admin/", "http:///admin/")
    ]
  )
  func urlDisplayName(url: String, expected: String) {
    let server = ServerConfig(url: url, version: .v6)
    let stack = makeStack(configs: [server])

    #expect(stack.operations.displayLabel(for: server.id) == expected)
    #expect(stack.registry.servers[0].url == url)
  }

  @Test("Returns nil for an unknown server")
  func unknownServer() {
    let stack = makeStack(configs: [
      ServerConfig(label: "Kitchen", url: "http://192.168.1.20", version: .v6)
    ])

    #expect(stack.operations.displayLabel(for: UUID()) == nil)
  }

  // MARK: - Lifecycle reads

  @Test("closeAll keeps the configurations and every read fails as not found")
  func closeAllKeepsConfigsAndReadsFail() async {
    let stack = makeStackWithTwoServers()
    let configs = stack.registry.servers

    await stack.lifecycle.closeAll()

    #expect(serviceA.closeCallCount == 1, "every handle closes exactly once")
    #expect(serviceB.closeCallCount == 1, "every handle closes exactly once")
    #expect(stack.registry.servers == configs)
    let statuses = await stack.operations.getBlockingStatus(scope: .all)
    #expect(Set(statuses.keys) == Set(configs.map(\.id)))
    for status in statuses.values {
      #expect(status == .failure(.unknown("Server not found")))
    }
  }

  @Test("closeAll refuses edits while it closes the handles")
  func closeAllRefusesEditsWhileClosing() async {
    let config = ServerConfig(id: serviceA.id, label: "Server A", url: serviceA.url, version: .v6)
    storage.servers = [config]
    factory.buildClientStub = serviceA
    let gate = CallGate()
    serviceA.closeHandler = {
      await gate.wait()
    }
    let stack = makeServerStack(connections: storage, clientFactory: factory)
    defer { gate.releaseAll() }
    let buildsBefore = factory.buildClientCallCount
    #expect(buildsBefore == 1, "start built the one handle")

    let closing = Task { await stack.lifecycle.closeAll() }
    await waitUntil { gate.waitingCount == 1 }

    #expect(
      stack.lifecycle.updateServer(id: config.id, label: "Renamed", url: config.url, credential: nil) == false,
      "an edit must not attach a handle while shutdown is in progress")
    let error = await #expect(throws: HoleberryError.self) {
      try await stack.lifecycle.addServer(label: "New", url: "http://new.local", credential: "")
    }
    #expect(error == .storageUnavailable)
    #expect(stack.lifecycle.deleteServer(id: config.id) == false)
    #expect(stack.registry.handle(for: config.id) == nil)
    #expect(factory.buildClientCallCount == buildsBefore, "no handle may be built while closing")

    gate.releaseAll()
    await closing.value
    #expect(stack.registry.handle(for: config.id) == nil)
    #expect(stack.registry.servers.map(\.id) == [config.id], "the saved configuration stays")
    #expect(serviceA.closeCallCount == 1)
  }

  @Test("getRecentBlocked checks cancellation before returning an empty list")
  func getRecentBlockedChecksCancellationWithoutServers() async {
    let stack = makeStack(configs: [])
    let interval = DateInterval(start: Date().addingTimeInterval(-3600), end: Date())
    let task = Task {
      try await stack.operations.getRecentBlocked(forClientIp: nil, interval: interval)
    }
    task.cancel()

    await #expect(throws: CancellationError.self) {
      try await task.value
    }
  }
}

@MainActor
@Suite("ServerOperator recent blocked merging")
struct ServerOperatorMergeTests {
  @Test("Merging keeps the newest entry per domain, counts occurrences, and sorts newest first")
  func mergeRecentBlockedRemovesDuplicatesKeepsNewestCountsAndSorts() {
    let t1 = Date(timeIntervalSince1970: 1_000)
    let t2 = Date(timeIntervalSince1970: 2_000)
    let t3 = Date(timeIntervalSince1970: 3_000)
    let entries = [
      BlockedDomain(domain: "a.example", timestamp: t1, fromClientIp: "10.0.0.1"),
      BlockedDomain(domain: "a.example", timestamp: t3, fromClientIp: "10.0.0.3"),
      BlockedDomain(domain: "b.example", timestamp: t2, fromClientIp: "10.0.0.2")
    ]

    let merged = ServerOperator.mergeRecentBlocked(entries)

    #expect(
      merged == [
        BlockedDomain(domain: "a.example", timestamp: t3, count: 2, fromClientIp: "10.0.0.3"),
        BlockedDomain(domain: "b.example", timestamp: t2, count: 1, fromClientIp: "10.0.0.2")
      ])
  }

  @Test("Merging an empty list returns an empty list")
  func mergeRecentBlockedEmpty() {
    #expect(ServerOperator.mergeRecentBlocked([]).isEmpty)
  }
}

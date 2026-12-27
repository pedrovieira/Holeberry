import Foundation
import HoleberryCoreTestSupport
import Testing

@testable import HoleberryCore

@MainActor
@Suite("ServerLifecycleCoordinator certificate trust")
struct ServerLifecycleCertificateTests {
  private let storage = MockConnectionStore()
  private let clientFactory = MockDNSClientFactory()
  private let versionDetector = MockPiholeVersionDetector()

  private func makeStack(
    urlSessionFactory: any URLSessionFactory = MockURLSessionFactory(),
    certificateProbe: any CertificateProbing,
    reachability: any NetworkReachabilityMonitoring = MockNetworkReachabilityMonitor(),
    allowsServerChanges: Bool = true,
    trustScheduler: MockPollScheduler = MockPollScheduler()
  ) -> ServerStack {
    makeServerStack(
      connections: storage,
      clientFactory: clientFactory,
      reachability: reachability,
      versionDetector: versionDetector,
      urlSessionFactory: urlSessionFactory,
      certificateProbe: certificateProbe,
      trustScheduler: trustScheduler,
      allowsServerChanges: allowsServerChanges
    )
  }

  // MARK: - addServer

  @Test("addServer stores a confirmed pin without probing")
  func addServerStoresConfirmedPin() async throws {
    let probe = MockCertificateProbe()
    probe.untrustedCertificateSHA256Stub = .success("probe-pin")
    let factory = MockURLSessionFactory()
    let stack = makeStack(urlSessionFactory: factory, certificateProbe: probe)

    try await stack.lifecycle.addServer(
      label: "Test",
      url: "https://test.local",
      credential: "secret",
      trust: .pinned(sha256: "abc123")
    )

    let config = try #require(stack.registry.servers.first)
    #expect(config.trust == .pinned(sha256: "abc123"))
    #expect(storage.servers.first?.trust == .pinned(sha256: "abc123"))
    #expect(probe.untrustedCertificateSHA256CallCount == 0, "a confirmed decision needs no probe")
    // The detection session and the client session both carry the confirmed pin.
    #expect(factory.pinnedCertificateSHA256History == ["abc123", "abc123"])
  }

  @Test("addServer rejects an unconfirmed self-signed certificate")
  func addServerRejectsUnconfirmedPin() async {
    let probe = MockCertificateProbe()
    probe.untrustedCertificateSHA256Stub = .success("abc123")
    let stack = makeStack(certificateProbe: probe)

    await #expect(throws: ServerError.tlsUntrusted) {
      try await stack.lifecycle.addServer(label: "Test", url: "https://test.local", credential: "secret")
    }

    #expect(stack.registry.servers.isEmpty)
    #expect(storage.servers.isEmpty)
    #expect(storage.saveServersCallCount == 0)
  }

  @Test("addServer stores system trust when the system trusts the certificate")
  func addServerStoresSystemTrust() async throws {
    let probe = MockCertificateProbe()
    probe.untrustedCertificateSHA256Stub = .success(nil)
    let stack = makeStack(certificateProbe: probe)

    try await stack.lifecycle.addServer(label: "Test", url: "https://test.local", credential: "secret")

    #expect(stack.registry.servers.first?.trust == .system)
    #expect(storage.servers.first?.trust == .system)
    #expect(probe.untrustedCertificateSHA256CallCount == 1)
  }

  @Test("addServer does not probe an HTTP server")
  func addServerSkipsHTTP() async throws {
    let probe = MockCertificateProbe()
    probe.untrustedCertificateSHA256Stub = .success("abc123")
    let stack = makeStack(certificateProbe: probe)

    try await stack.lifecycle.addServer(label: "Test", url: "http://test.local", credential: "secret")

    #expect(stack.registry.servers.first?.trust == nil)
    #expect(probe.untrustedCertificateSHA256CallCount == 0)
  }

  @Test("addServer ignores a supplied trust for an HTTP server")
  func addServerIgnoresTrustForHTTP() async throws {
    let probe = MockCertificateProbe()
    probe.untrustedCertificateSHA256Stub = .success("abc123")
    let stack = makeStack(certificateProbe: probe)

    try await stack.lifecycle.addServer(
      label: "Test",
      url: "http://test.local",
      credential: "secret",
      trust: .pinned(sha256: "ignored")
    )

    #expect(stack.registry.servers.first?.trust == nil)
    #expect(storage.servers.first?.trust == nil)
    #expect(probe.untrustedCertificateSHA256CallCount == 0)
  }

  // MARK: - checkCertificate

  @Test("checkCertificate skips plain HTTP")
  func checkCertificateSkipsHTTP() async throws {
    let probe = MockCertificateProbe()
    probe.untrustedCertificateSHA256Stub = .success("abc123")
    let stack = makeStack(certificateProbe: probe)

    let trust = try await stack.lifecycle.checkCertificate(url: "http://test.local")

    #expect(trust == nil)
    #expect(probe.untrustedCertificateSHA256CallCount == 0)
    #expect(stack.registry.servers.isEmpty)
    #expect(storage.servers.isEmpty)
  }

  @Test("checkCertificate reports system trust without saving")
  func checkCertificateReportsSystemTrust() async throws {
    let probe = MockCertificateProbe()
    probe.untrustedCertificateSHA256Stub = .success(nil)
    let stack = makeStack(certificateProbe: probe)

    let trust = try await stack.lifecycle.checkCertificate(url: "https://test.local")

    #expect(trust == .system)
    #expect(probe.untrustedCertificateSHA256LastURL?.host == "test.local")
    #expect(stack.registry.servers.isEmpty)
    #expect(storage.servers.isEmpty)
  }

  @Test("checkCertificate reports the rejected fingerprint without saving")
  func checkCertificateReportsFingerprint() async throws {
    let probe = MockCertificateProbe()
    probe.untrustedCertificateSHA256Stub = .success("abc123")
    let stack = makeStack(certificateProbe: probe)

    let trust = try await stack.lifecycle.checkCertificate(url: "https://test.local:8443/admin")

    #expect(trust == .pinned(sha256: "abc123"))
    #expect(probe.untrustedCertificateSHA256LastURL?.absoluteString == "https://test.local:8443")
    #expect(stack.registry.servers.isEmpty)
    #expect(storage.servers.isEmpty)
  }

  @Test("checkCertificate rejects an invalid URL")
  func checkCertificateRejectsInvalidURL() async {
    let probe = MockCertificateProbe()
    let stack = makeStack(certificateProbe: probe)

    await #expect(throws: ServerError.invalidServerURL) {
      try await stack.lifecycle.checkCertificate(url: "ftp://host")
    }

    #expect(probe.untrustedCertificateSHA256CallCount == 0)
  }

  @Test("checkCertificate propagates a probe network error and saves nothing")
  func checkCertificatePropagatesProbeError() async {
    let probe = MockCertificateProbe()
    probe.untrustedCertificateSHA256Stub = .failure(ServerError.network("offline"))
    let stack = makeStack(certificateProbe: probe)

    await #expect(throws: ServerError.network("offline")) {
      try await stack.lifecycle.checkCertificate(url: "https://test.local")
    }

    #expect(probe.untrustedCertificateSHA256CallCount == 1)
    #expect(stack.registry.servers.isEmpty)
    #expect(storage.servers.isEmpty)
    #expect(storage.saveServersCallCount == 0)
  }

  @Test("checkCertificate propagates CancellationError and saves nothing")
  func checkCertificatePropagatesCancellation() async {
    let probe = MockCertificateProbe()
    probe.untrustedCertificateSHA256Stub = .failure(CancellationError())
    let stack = makeStack(certificateProbe: probe)

    await #expect(throws: CancellationError.self) {
      try await stack.lifecycle.checkCertificate(url: "https://test.local")
    }

    #expect(stack.registry.servers.isEmpty)
    #expect(storage.servers.isEmpty)
    #expect(storage.saveServersCallCount == 0)
  }

  // MARK: - startTrustBackfill

  @Test("start() makes no certificate probe")
  func startMakesNoProbe() async {
    let config = ServerConfig(label: "Test", url: "https://test.local", version: .v6)
    storage.servers = [config]
    let probe = MockCertificateProbe()
    probe.untrustedCertificateSHA256Stub = .success("new-pin")
    let scheduler = MockPollScheduler()
    let stack = makeStack(certificateProbe: probe, trustScheduler: scheduler)

    await settle()

    #expect(probe.untrustedCertificateSHA256CallCount == 0)
    #expect(!scheduler.isRunning)
    #expect(stack.registry.servers.first?.trust == nil)
  }

  @Test("startTrustBackfill starts the loop and the first tick probes")
  func startTrustBackfillProbesOnFirstTick() async {
    let config = ServerConfig(label: "Test", url: "https://test.local", version: .v6)
    storage.servers = [config]
    let probe = MockCertificateProbe()
    probe.untrustedCertificateSHA256Stub = .success("new-pin")
    let scheduler = MockPollScheduler()
    let stack = makeStack(certificateProbe: probe, trustScheduler: scheduler)

    stack.lifecycle.startTrustBackfill()
    stack.lifecycle.startTrustBackfill()

    #expect(scheduler.startCount == 1, "starting again must not stack a second loop")
    #expect(scheduler.lastInterval == 30)
    #expect(scheduler.isRunning)

    await scheduler.fireTick()

    #expect(probe.untrustedCertificateSHA256CallCount == 1)
    #expect(probe.untrustedCertificateSHA256LastURL?.host == "test.local")
    #expect(stack.registry.servers.first?.trust == .pinned(sha256: "new-pin"))
    #expect(storage.servers.first?.trust == .pinned(sha256: "new-pin"))
    #expect(!scheduler.isRunning, "the loop stops once every HTTPS server is decided")
  }

  @Test("the backfill probes only undecided HTTPS servers and stops")
  func backfillFillsOnlyUnprobedHTTPS() async {
    let unprobed = ServerConfig(label: "Unprobed", url: "https://unprobed.local", version: .v6)
    let plainHTTP = ServerConfig(label: "Plain", url: "http://plain.local", version: .v6)
    let systemTrusted = ServerConfig(
      label: "System",
      url: "https://system.local",
      version: .v6,
      trust: .system
    )
    let pinned = ServerConfig(
      label: "Pinned",
      url: "https://pinned.local",
      version: .v6,
      trust: .pinned(sha256: "keep-me")
    )
    storage.servers = [unprobed, plainHTTP, systemTrusted, pinned]
    let probe = MockCertificateProbe()
    probe.untrustedCertificateSHA256Stub = .success("new-pin")
    let scheduler = MockPollScheduler()
    let stack = makeStack(certificateProbe: probe, trustScheduler: scheduler)

    stack.lifecycle.startTrustBackfill()
    #expect(scheduler.isRunning)
    await scheduler.fireTick()

    #expect(probe.untrustedCertificateSHA256CallCount == 1)
    #expect(probe.untrustedCertificateSHA256LastURL?.host == "unprobed.local")
    #expect(stack.registry.servers.first { $0.id == unprobed.id }?.trust == .pinned(sha256: "new-pin"))
    #expect(stack.registry.servers.first { $0.id == plainHTTP.id }?.trust == nil)
    #expect(stack.registry.servers.first { $0.id == systemTrusted.id }?.trust == .system)
    #expect(stack.registry.servers.first { $0.id == pinned.id }?.trust == .pinned(sha256: "keep-me"))
    #expect(storage.servers.first { $0.id == unprobed.id }?.trust == .pinned(sha256: "new-pin"))
    #expect(!scheduler.isRunning)

    // Once every server has a decision, a stray tick probes nothing.
    await scheduler.fireTick()
    #expect(probe.untrustedCertificateSHA256CallCount == 1)
  }

  @Test("the backfill stores system trust for a system-trusted certificate")
  func backfillStoresSystemTrust() async {
    let config = ServerConfig(label: "Test", url: "https://test.local", version: .v6)
    storage.servers = [config]
    let probe = MockCertificateProbe()
    probe.untrustedCertificateSHA256Stub = .success(nil)
    let scheduler = MockPollScheduler()
    let stack = makeStack(certificateProbe: probe, trustScheduler: scheduler)

    stack.lifecycle.startTrustBackfill()
    await scheduler.fireTick()

    #expect(stack.registry.servers.first?.trust == .system)
    #expect(storage.servers.first?.trust == .system)
    #expect(probe.untrustedCertificateSHA256CallCount == 1)
    #expect(!scheduler.isRunning)
  }

  @Test("a failed tick leaves trust unset and the next tick retries")
  func backfillRetriesFailedProbe() async {
    let config = ServerConfig(label: "Test", url: "https://test.local", version: .v6)
    storage.servers = [config]
    let attempts = LockedCounter()
    let probe = MockCertificateProbe()
    probe.untrustedCertificateSHA256Handler = { _ in
      if attempts.next() == 1 {
        throw ServerError.network("offline")
      }
      return "new-pin"
    }
    let scheduler = MockPollScheduler()
    let stack = makeStack(certificateProbe: probe, trustScheduler: scheduler)

    stack.lifecycle.startTrustBackfill()
    await scheduler.fireTick()

    #expect(stack.registry.servers.first?.trust == nil)
    #expect(storage.servers.first?.trust == nil)
    #expect(storage.saveServersCallCount == 0)
    #expect(scheduler.isRunning, "a failed probe leaves work for the next tick")

    await scheduler.fireTick()

    #expect(stack.registry.servers.first?.trust == .pinned(sha256: "new-pin"))
    #expect(storage.servers.first?.trust == .pinned(sha256: "new-pin"))
    #expect(attempts.value == 2)
    #expect(!scheduler.isRunning)
  }

  @Test("a cancelled tick saves nothing")
  func cancelledTickSavesNothing() async {
    let config = ServerConfig(label: "Test", url: "https://test.local", version: .v6)
    storage.servers = [config]
    let gate = CallGate()
    let probe = MockCertificateProbe()
    probe.untrustedCertificateSHA256Handler = { _ in
      await gate.wait()
      try Task.checkCancellation()
      return "new-pin"
    }
    let scheduler = MockPollScheduler()
    let stack = makeStack(certificateProbe: probe, trustScheduler: scheduler)

    stack.lifecycle.startTrustBackfill()
    let tick = Task { await scheduler.fireTick() }
    await waitUntil { gate.waitingCount == 1 }

    tick.cancel()
    gate.releaseAll()
    await tick.value

    #expect(stack.registry.servers.first?.trust == nil)
    #expect(storage.servers.first?.trust == nil)
    #expect(scheduler.isRunning, "a cancelled pass leaves the loop for a later tick")
  }

  @Test("startTrustBackfill does not start when every HTTPS server is decided")
  func startSkipsWhenAllDecided() async {
    storage.servers = [
      ServerConfig(label: "System", url: "https://system.local", version: .v6, trust: .system),
      ServerConfig(label: "Pinned", url: "https://pinned.local", version: .v6, trust: .pinned(sha256: "keep-me")),
      ServerConfig(label: "Plain", url: "http://plain.local", version: .v6)
    ]
    let probe = MockCertificateProbe()
    probe.untrustedCertificateSHA256Stub = .success("new-pin")
    let scheduler = MockPollScheduler()
    let stack = makeStack(certificateProbe: probe, trustScheduler: scheduler)

    stack.lifecycle.startTrustBackfill()

    #expect(scheduler.startCount == 0)
    #expect(!scheduler.isRunning)
    #expect(probe.untrustedCertificateSHA256CallCount == 0)
  }

  @Test("startTrustBackfill does not start when server changes are disabled")
  func startSkipsWhenChangesDisabled() async {
    let config = ServerConfig(label: "Test", url: "https://test.local", version: .v6)
    storage.servers = [config]
    let probe = MockCertificateProbe()
    probe.untrustedCertificateSHA256Stub = .success("new-pin")
    let scheduler = MockPollScheduler()
    let stack = makeStack(certificateProbe: probe, allowsServerChanges: false, trustScheduler: scheduler)

    stack.lifecycle.startTrustBackfill()

    #expect(scheduler.startCount == 0)
    #expect(!scheduler.isRunning)
    #expect(probe.untrustedCertificateSHA256CallCount == 0)
    #expect(stack.registry.servers.first?.trust == nil)
  }

  @Test("losing the network stops the backfill loop")
  func losingNetworkStopsBackfillLoop() {
    storage.servers = [ServerConfig(label: "Test", url: "https://test.local", version: .v6)]
    let scheduler = MockPollScheduler()
    let reachability = MockNetworkReachabilityMonitor()
    let stack = makeStack(
      certificateProbe: MockCertificateProbe(),
      reachability: reachability,
      trustScheduler: scheduler
    )
    stack.lifecycle.startTrustBackfill()
    #expect(scheduler.isRunning)

    reachability.send(.lost)

    #expect(!scheduler.isRunning)
  }

  @Test("startTrustBackfill does nothing while offline")
  func startTrustBackfillDoesNothingWhileOffline() {
    storage.servers = [ServerConfig(label: "Test", url: "https://test.local", version: .v6)]
    let probe = MockCertificateProbe()
    let scheduler = MockPollScheduler()
    let stack = makeStack(
      certificateProbe: probe,
      reachability: MockNetworkReachabilityMonitor(isConnected: false),
      trustScheduler: scheduler
    )

    stack.lifecycle.startTrustBackfill()

    #expect(scheduler.startCount == 0)
    #expect(!scheduler.isRunning)
    #expect(probe.untrustedCertificateSHA256CallCount == 0)
  }

  @Test("the network returning restarts the backfill for an undecided server")
  func networkReturningRestartsBackfillForUndecidedServer() async {
    storage.servers = [ServerConfig(label: "Test", url: "https://test.local", version: .v6)]
    let probe = MockCertificateProbe()
    probe.untrustedCertificateSHA256Stub = .success("new-pin")
    let scheduler = MockPollScheduler()
    let reachability = MockNetworkReachabilityMonitor()
    let stack = makeStack(
      certificateProbe: probe,
      reachability: reachability,
      trustScheduler: scheduler
    )
    stack.lifecycle.startTrustBackfill()
    reachability.send(.lost)

    reachability.send(.available)

    #expect(scheduler.isRunning)
    await scheduler.fireTick()
    #expect(probe.untrustedCertificateSHA256CallCount == 1)
  }

  @Test("a path change restarts a running backfill")
  func pathChangeRestartsRunningBackfill() {
    storage.servers = [ServerConfig(label: "Test", url: "https://test.local", version: .v6)]
    let scheduler = MockPollScheduler()
    let reachability = MockNetworkReachabilityMonitor()
    let stack = makeStack(
      certificateProbe: MockCertificateProbe(),
      reachability: reachability,
      trustScheduler: scheduler
    )
    stack.lifecycle.startTrustBackfill()
    #expect(scheduler.startCount == 1)

    reachability.send(.available)

    #expect(scheduler.startCount == 2)
    #expect(scheduler.isRunning)
  }

  @Test("the network returning does not start the backfill when every server is decided")
  func networkReturningDoesNotStartWhenAllDecided() {
    storage.servers = [
      ServerConfig(label: "System", url: "https://system.local", version: .v6, trust: .system),
      ServerConfig(label: "Pinned", url: "https://pinned.local", version: .v6, trust: .pinned(sha256: "pin")),
      ServerConfig(label: "Plain", url: "http://plain.local", version: .v6)
    ]
    let probe = MockCertificateProbe()
    let scheduler = MockPollScheduler()
    let reachability = MockNetworkReachabilityMonitor()
    let stack = makeStack(
      certificateProbe: probe,
      reachability: reachability,
      trustScheduler: scheduler
    )

    withExtendedLifetime(stack) {
      reachability.send(.lost)
      reachability.send(.available)

      #expect(scheduler.startCount == 0)
      #expect(!scheduler.isRunning)
      #expect(probe.untrustedCertificateSHA256CallCount == 0)
    }
  }

  @Test("the network returning after closeAll does not start the backfill")
  func networkReturningAfterCloseAllDoesNotStartBackfill() async {
    storage.servers = [ServerConfig(label: "Test", url: "https://test.local", version: .v6)]
    let scheduler = MockPollScheduler()
    let reachability = MockNetworkReachabilityMonitor()
    let stack = makeStack(
      certificateProbe: MockCertificateProbe(),
      reachability: reachability,
      trustScheduler: scheduler
    )
    stack.lifecycle.startTrustBackfill()
    await stack.lifecycle.closeAll()
    #expect(!scheduler.isRunning)

    reachability.send(.available)

    #expect(!scheduler.isRunning)
  }

  // MARK: - updateServer

  @Test("updateServer refuses a changed HTTPS URL with no confirmed trust")
  func updateServerRefusesUndecidedHTTPSURLChange() async {
    let original = ServerConfig(
      label: "Test",
      url: "https://old.local",
      version: .v6,
      trust: .pinned(sha256: "old-pin")
    )
    storage.servers = [original]
    let probe = MockCertificateProbe()
    probe.untrustedCertificateSHA256Stub = .success("new-pin")
    let factory = MockURLSessionFactory()
    let scheduler = MockPollScheduler()
    let stack = makeStack(
      urlSessionFactory: factory,
      certificateProbe: probe,
      trustScheduler: scheduler
    )
    let generation = stack.lifecycle.trustGeneration(for: original.id)
    let sessionsBefore = factory.makeSessionCallCount

    let updated = stack.lifecycle.updateServer(
      id: original.id,
      label: nil,
      url: "https://new.local",
      credential: nil
    )

    await settle()
    #expect(!updated)
    #expect(stack.registry.servers.first?.url == "https://old.local")
    #expect(stack.registry.servers.first?.trust == .pinned(sha256: "old-pin"))
    #expect(storage.servers.first?.url == "https://old.local")
    #expect(storage.servers.first?.trust == .pinned(sha256: "old-pin"))
    #expect(stack.lifecycle.trustGeneration(for: original.id) == generation, "no generation bump")
    #expect(probe.untrustedCertificateSHA256CallCount == 0)
    #expect(scheduler.startCount == 0, "the backfill is not started")
    #expect(!scheduler.isRunning)
    #expect(factory.makeSessionCallCount == sessionsBefore, "no client is rebuilt for the refused URL")
  }

  @Test("a metadata-only edit does not restart a running loop")
  func metadataOnlyEditDoesNotRestartBackfill() async {
    let config = ServerConfig(label: "Test", url: "https://test.local", version: .v6)
    storage.servers = [config]
    let scheduler = MockPollScheduler()
    let stack = makeStack(certificateProbe: MockCertificateProbe(), trustScheduler: scheduler)

    stack.lifecycle.startTrustBackfill()
    #expect(scheduler.isRunning)

    let updated = stack.lifecycle.updateServer(
      id: config.id,
      label: "Renamed",
      url: "https://test.local",
      credential: nil
    )

    #expect(updated)
    #expect(scheduler.startCount == 1)
    #expect(scheduler.stopCount == 0)
    #expect(scheduler.isRunning)
  }

  @Test("updateServer starts the backfill for an unprobed HTTPS server with an unchanged URL")
  func updateServerProbesUnprobedHTTPS() async {
    let original = ServerConfig(label: "Test", url: "https://test.local", version: .v6)
    storage.servers = [original]
    let probe = MockCertificateProbe()
    probe.untrustedCertificateSHA256Stub = .success("new-pin")
    let scheduler = MockPollScheduler()
    let stack = makeStack(certificateProbe: probe, trustScheduler: scheduler)

    let updated = stack.lifecycle.updateServer(
      id: original.id,
      label: "Renamed",
      url: "https://test.local",
      credential: nil
    )

    #expect(updated)
    #expect(scheduler.isRunning)

    await scheduler.fireTick()

    #expect(stack.registry.servers.first?.trust == .pinned(sha256: "new-pin"))
    #expect(probe.untrustedCertificateSHA256CallCount == 1)
    #expect(probe.untrustedCertificateSHA256LastURL?.host == "test.local")
    #expect(storage.servers.first?.trust == .pinned(sha256: "new-pin"))
  }

  @Test("updateServer keeps a pinned trust and does not start the loop when the URL is unchanged")
  func updateServerKeepsPinnedTrustWhenURLUnchanged() async {
    let original = ServerConfig(
      label: "Test",
      url: "https://test.local",
      version: .v6,
      trust: .pinned(sha256: "old-pin")
    )
    storage.servers = [original]
    let probe = MockCertificateProbe()
    probe.untrustedCertificateSHA256Stub = .success("new-pin")
    let scheduler = MockPollScheduler()
    let stack = makeStack(certificateProbe: probe, trustScheduler: scheduler)

    let updated = stack.lifecycle.updateServer(
      id: original.id,
      label: "Renamed",
      url: "https://test.local",
      credential: nil
    )

    await settle()
    #expect(updated)
    #expect(stack.registry.servers.first?.trust == .pinned(sha256: "old-pin"))
    #expect(storage.servers.first?.trust == .pinned(sha256: "old-pin"))
    #expect(probe.untrustedCertificateSHA256CallCount == 0)
    #expect(scheduler.startCount == 0)
    #expect(!scheduler.isRunning)
  }

  @Test("updateServer keeps system trust and does not start the loop on a metadata edit")
  func updateServerKeepsSystemTrustOnMetadataEdit() async {
    let original = ServerConfig(
      label: "Test",
      url: "https://test.local",
      version: .v6,
      trust: .system
    )
    storage.servers = [original]
    let probe = MockCertificateProbe()
    probe.untrustedCertificateSHA256Stub = .success("new-pin")
    let scheduler = MockPollScheduler()
    let stack = makeStack(certificateProbe: probe, trustScheduler: scheduler)

    let updated = stack.lifecycle.updateServer(
      id: original.id,
      label: "Renamed",
      url: "https://test.local",
      credential: nil
    )

    await settle()
    #expect(updated)
    #expect(stack.registry.servers.first?.trust == .system)
    #expect(storage.servers.first?.trust == .system)
    #expect(probe.untrustedCertificateSHA256CallCount == 0)
    #expect(scheduler.startCount == 0)
    #expect(!scheduler.isRunning)
  }

  @Test("a URL change to HTTPS stores the confirmed system trust without probing")
  func updateServerStoresConfirmedTrustOnURLChange() async {
    let original = ServerConfig(
      label: "Test",
      url: "https://old.local",
      version: .v6,
      trust: .pinned(sha256: "old-pin")
    )
    storage.servers = [original]
    let probe = MockCertificateProbe()
    probe.untrustedCertificateSHA256Stub = .success("probe-pin")
    let factory = MockURLSessionFactory()
    let scheduler = MockPollScheduler()
    let stack = makeStack(
      urlSessionFactory: factory,
      certificateProbe: probe,
      trustScheduler: scheduler
    )

    let updated = stack.lifecycle.updateServer(
      id: original.id,
      label: nil,
      url: "https://new.local",
      credential: nil,
      trust: .system
    )

    await settle()
    #expect(updated)
    #expect(stack.registry.servers.first?.trust == .system)
    #expect(storage.servers.first?.trust == .system)
    #expect(probe.untrustedCertificateSHA256CallCount == 0)
    #expect(scheduler.startCount == 0)
    #expect(!scheduler.isRunning)
    #expect(stack.lifecycle.trustGeneration(for: original.id) == 1)
    #expect(factory.lastHost == "new.local")
    #expect(factory.lastPinnedCertificateSHA256 == nil, "system trust pins no certificate")
  }

  @Test("an admin URL edit that normalizes to the saved URL keeps the pin and generation")
  func updateServerNormalizedURLKeepsPin() async {
    let original = ServerConfig(
      label: "Test",
      url: "https://pi.local",
      version: .v6,
      trust: .pinned(sha256: "old-pin")
    )
    storage.servers = [original]
    let probe = MockCertificateProbe()
    probe.untrustedCertificateSHA256Stub = .success("new-pin")
    let scheduler = MockPollScheduler()
    let stack = makeStack(certificateProbe: probe, trustScheduler: scheduler)
    let generation = stack.lifecycle.trustGeneration(for: original.id)

    let updated = stack.lifecycle.updateServer(
      id: original.id,
      label: "Test",
      url: "https://pi.local/admin",
      credential: nil,
      trust: .pinned(sha256: "other")
    )

    await settle()
    #expect(updated)
    #expect(stack.registry.servers.first?.url == "https://pi.local")
    #expect(stack.registry.servers.first?.trust == .pinned(sha256: "old-pin"))
    #expect(storage.servers.first?.trust == .pinned(sha256: "old-pin"))
    #expect(stack.lifecycle.trustGeneration(for: original.id) == generation)
    #expect(probe.untrustedCertificateSHA256CallCount == 0)
    #expect(scheduler.startCount == 0)
  }

  @Test("an unchanged URL keeps its saved trust and ignores a passed decision")
  func updateServerIgnoresTrustWhenURLUnchanged() async {
    let original = ServerConfig(
      label: "Test",
      url: "https://test.local",
      version: .v6,
      trust: .pinned(sha256: "old-pin")
    )
    storage.servers = [original]
    let probe = MockCertificateProbe()
    let scheduler = MockPollScheduler()
    let stack = makeStack(certificateProbe: probe, trustScheduler: scheduler)

    let updated = stack.lifecycle.updateServer(
      id: original.id,
      label: "Renamed",
      url: "https://test.local",
      credential: nil,
      trust: .pinned(sha256: "ignored")
    )

    await settle()
    #expect(updated)
    #expect(stack.registry.servers.first?.trust == .pinned(sha256: "old-pin"))
    #expect(storage.servers.first?.trust == .pinned(sha256: "old-pin"))
    #expect(probe.untrustedCertificateSHA256CallCount == 0)
    #expect(scheduler.startCount == 0)
    #expect(!scheduler.isRunning)
  }

  @Test("a URL change to HTTP with no trust succeeds and clears the decision")
  func updateServerChangesToHTTPWithNoTrust() async {
    let original = ServerConfig(
      label: "Test",
      url: "https://old.local",
      version: .v6,
      trust: .pinned(sha256: "old-pin")
    )
    storage.servers = [original]
    let probe = MockCertificateProbe()
    let scheduler = MockPollScheduler()
    let stack = makeStack(certificateProbe: probe, trustScheduler: scheduler)

    let updated = stack.lifecycle.updateServer(
      id: original.id,
      label: nil,
      url: "http://plain.local",
      credential: nil
    )

    await settle()
    #expect(updated)
    #expect(stack.registry.servers.first?.url == "http://plain.local")
    #expect(stack.registry.servers.first?.trust == nil)
    #expect(storage.servers.first?.trust == nil)
    #expect(probe.untrustedCertificateSHA256CallCount == 0)
    #expect(scheduler.startCount == 0)
    #expect(!scheduler.isRunning)
    #expect(stack.lifecycle.trustGeneration(for: original.id) == 1)
  }

  // MARK: - Stale ticks

  @Test("a tick for an abandoned URL does not save its trust decision")
  func tickForAbandonedURLIsNotSaved() async {
    let original = ServerConfig(label: "Test", url: "https://a.local", version: .v6)
    storage.servers = [original]
    let gate = CallGate()
    let probe = MockCertificateProbe()
    probe.untrustedCertificateSHA256Handler = { url in
      await gate.wait()
      return "pin-\(url.host ?? "unknown")"
    }
    let scheduler = MockPollScheduler()
    let stack = makeStack(certificateProbe: probe, trustScheduler: scheduler)

    stack.lifecycle.startTrustBackfill()
    let tick = Task { await scheduler.fireTick() }
    await waitUntil { gate.waitingCount == 1 }

    // Move to a plain-HTTP URL while the tick is pending, so no further probe starts.
    let updated = stack.lifecycle.updateServer(
      id: original.id,
      label: nil,
      url: "http://c.local",
      credential: nil
    )
    #expect(updated)
    gate.releaseAll()
    await tick.value

    #expect(stack.registry.servers.first?.trust == nil)
    #expect(storage.servers.first?.trust == nil)
    #expect(probe.untrustedCertificateSHA256CallCount == 1)
    #expect(!scheduler.isRunning, "no undecided HTTPS server remains")
  }

  @Test("an older tick cannot fill trust after the URL returns to its value")
  func olderTickIsNotSavedWhenURLReturnsToSameValue() async {
    let original = ServerConfig(label: "Test", url: "https://a.local", version: .v6)
    storage.servers = [original]
    let olderGate = CallGate()
    let probe = MockCertificateProbe()
    probe.untrustedCertificateSHA256Handler = { _ in
      await olderGate.wait()
      return "x-pin"
    }
    let scheduler = MockPollScheduler()
    let stack = makeStack(certificateProbe: probe, trustScheduler: scheduler)

    // The first tick probes A and holds.
    stack.lifecycle.startTrustBackfill()
    let olderTick = Task { await scheduler.fireTick() }
    await waitUntil { olderGate.waitingCount == 1 }

    // A → HTTP bumps the generation; HTTP → A with a confirmed decision bumps
    // it again. The probe still targets A, but its decision is now stale.
    #expect(
      stack.lifecycle.updateServer(
        id: original.id,
        label: nil,
        url: "http://c.local",
        credential: nil
      ))
    #expect(
      stack.lifecycle.updateServer(
        id: original.id,
        label: nil,
        url: "https://a.local",
        credential: nil,
        trust: .system
      ))

    olderGate.releaseAll()
    await olderTick.value

    #expect(stack.registry.servers.first?.trust == .system)
    #expect(storage.servers.first?.trust == .system)
    #expect(!scheduler.isRunning, "no undecided HTTPS server remains")
  }

  @Test("an older tick cannot replace trust saved by a newer tick")
  func olderTickCannotReplaceNewerTrust() async {
    let original = ServerConfig(label: "Test", url: "https://a.local", version: .v6)
    storage.servers = [original]
    let olderGate = CallGate()
    let newerGate = CallGate()
    let probeCount = LockedCounter()
    let probe = MockCertificateProbe()
    probe.untrustedCertificateSHA256Handler = { _ in
      if probeCount.next() == 1 {
        await olderGate.wait()
        return "x-pin"
      }
      await newerGate.wait()
      return "y-pin"
    }
    let scheduler = MockPollScheduler()
    let stack = makeStack(certificateProbe: probe, trustScheduler: scheduler)

    stack.lifecycle.startTrustBackfill()
    let olderTick = Task { await scheduler.fireTick() }
    await waitUntil { olderGate.waitingCount == 1 }
    let newerTick = Task { await scheduler.fireTick() }
    await waitUntil { newerGate.waitingCount == 1 }

    // The newer tick saves first; the older one must not replace it.
    newerGate.releaseAll()
    await newerTick.value
    #expect(stack.registry.servers.first?.trust == .pinned(sha256: "y-pin"))

    olderGate.releaseAll()
    await olderTick.value

    #expect(stack.registry.servers.first?.trust == .pinned(sha256: "y-pin"))
    #expect(storage.servers.first?.trust == .pinned(sha256: "y-pin"))
  }

  @Test("a metadata-only edit keeps an in-flight tick's generation")
  func metadataOnlyEditDoesNotInvalidateProbe() async {
    let original = ServerConfig(label: "Test", url: "https://a.local", version: .v6)
    storage.servers = [original]
    let gate = CallGate()
    let probe = MockCertificateProbe()
    probe.untrustedCertificateSHA256Handler = { _ in
      await gate.wait()
      return "x-pin"
    }
    let scheduler = MockPollScheduler()
    let stack = makeStack(certificateProbe: probe, trustScheduler: scheduler)

    stack.lifecycle.startTrustBackfill()
    let tick = Task { await scheduler.fireTick() }
    await waitUntil { gate.waitingCount == 1 }

    // A metadata edit keeps the URL, so the in-flight tick stays valid.
    #expect(
      stack.lifecycle.updateServer(
        id: original.id,
        label: "Renamed",
        url: "https://a.local",
        credential: nil
      ))

    gate.releaseAll()
    await tick.value

    #expect(stack.registry.servers.first?.trust == .pinned(sha256: "x-pin"))
    #expect(storage.servers.first?.trust == .pinned(sha256: "x-pin"))
  }

  // MARK: - closeAll

  @Test("closeAll stops the backfill loop")
  func closeAllStopsBackfill() async {
    let config = ServerConfig(label: "Test", url: "https://test.local", version: .v6)
    storage.servers = [config]
    let scheduler = MockPollScheduler()
    let stack = makeStack(certificateProbe: MockCertificateProbe(), trustScheduler: scheduler)

    stack.lifecycle.startTrustBackfill()
    #expect(scheduler.isRunning)

    await stack.lifecycle.closeAll()

    #expect(!scheduler.isRunning)
    #expect(scheduler.stopCount >= 1)
  }

  // MARK: - persistTrust

  @Test("persistTrust fills an empty trust decision")
  func persistTrustFillsEmptyDecision() {
    let original = ServerConfig(label: "Test", url: "https://test.local", version: .v6)
    storage.servers = [original]
    let stack = makeStack(certificateProbe: MockCertificateProbe())

    let saved = stack.lifecycle.persistTrust(
      .pinned(sha256: "x-pin"),
      for: original.id,
      expectedURL: original.url,
      generation: stack.lifecycle.trustGeneration(for: original.id)
    )

    #expect(saved)
    #expect(stack.registry.servers.first?.trust == .pinned(sha256: "x-pin"))
    #expect(storage.servers.first?.trust == .pinned(sha256: "x-pin"))
  }

  @Test("persistTrust never replaces a pinned decision")
  func persistTrustKeepsPinnedDecision() {
    let original = ServerConfig(
      label: "Test",
      url: "https://test.local",
      version: .v6,
      trust: .pinned(sha256: "y-pin")
    )
    storage.servers = [original]
    let stack = makeStack(certificateProbe: MockCertificateProbe())

    let saved = stack.lifecycle.persistTrust(
      .pinned(sha256: "x-pin"),
      for: original.id,
      expectedURL: original.url,
      generation: stack.lifecycle.trustGeneration(for: original.id)
    )

    #expect(!saved)
    #expect(stack.registry.servers.first?.trust == .pinned(sha256: "y-pin"))
    #expect(storage.servers.first?.trust == .pinned(sha256: "y-pin"))
    #expect(storage.saveServersCallCount == 0)
  }

  @Test("persistTrust never replaces a system decision")
  func persistTrustKeepsSystemDecision() {
    let original = ServerConfig(
      label: "Test",
      url: "https://test.local",
      version: .v6,
      trust: .system
    )
    storage.servers = [original]
    let stack = makeStack(certificateProbe: MockCertificateProbe())

    let saved = stack.lifecycle.persistTrust(
      .pinned(sha256: "x-pin"),
      for: original.id,
      expectedURL: original.url,
      generation: stack.lifecycle.trustGeneration(for: original.id)
    )

    #expect(!saved)
    #expect(stack.registry.servers.first?.trust == .system)
    #expect(storage.servers.first?.trust == .system)
    #expect(storage.saveServersCallCount == 0)
  }

  // MARK: - replaceTrust

  @Test("replaceTrust saves the confirmed decision and rebuilds the client")
  func replaceTrustSavesConfirmedDecision() async {
    let original = ServerConfig(
      label: "Test",
      url: "https://test.local",
      version: .v6,
      trust: .pinned(sha256: "old-pin")
    )
    storage.servers = [original]
    let factory = MockURLSessionFactory()
    let stack = makeStack(urlSessionFactory: factory, certificateProbe: MockCertificateProbe())
    let oldGeneration = stack.lifecycle.trustGeneration(for: original.id)

    let replaced = stack.lifecycle.replaceTrust(
      .pinned(sha256: "new-pin"),
      for: original.id,
      expectedURL: original.url,
      expectedTrust: original.trust
    )

    await settle()
    #expect(replaced)
    #expect(stack.registry.servers.first?.trust == .pinned(sha256: "new-pin"))
    #expect(storage.servers.first?.trust == .pinned(sha256: "new-pin"))
    #expect(stack.lifecycle.trustGeneration(for: original.id) == oldGeneration + 1)
    #expect(factory.lastPinnedCertificateSHA256 == "new-pin")
    #expect(factory.makeSessionCallCount == 2, "the load session plus the rebuilt client session")

    // A probe started before the replacement can no longer write.
    let lateProbeSaved = stack.lifecycle.persistTrust(
      .system,
      for: original.id,
      expectedURL: original.url,
      generation: oldGeneration
    )
    #expect(!lateProbeSaved)
    #expect(stack.registry.servers.first?.trust == .pinned(sha256: "new-pin"))
  }

  @Test("replaceTrust accepts an equal decision without rebuilding")
  func replaceTrustEqualDecisionIsNoOp() async {
    let original = ServerConfig(
      label: "Test",
      url: "https://test.local",
      version: .v6,
      trust: .pinned(sha256: "same-pin")
    )
    storage.servers = [original]
    let factory = MockURLSessionFactory()
    let stack = makeStack(urlSessionFactory: factory, certificateProbe: MockCertificateProbe())

    let replaced = stack.lifecycle.replaceTrust(
      .pinned(sha256: "same-pin"),
      for: original.id,
      expectedURL: original.url,
      expectedTrust: original.trust
    )

    #expect(replaced)
    #expect(storage.saveServersCallCount == 0)
    #expect(factory.makeSessionCallCount == 1, "only the load session")
  }

  @Test("replaceTrust refuses a URL mismatch")
  func replaceTrustRefusesURLMismatch() {
    let original = ServerConfig(
      label: "Test",
      url: "https://test.local",
      version: .v6,
      trust: .pinned(sha256: "old-pin")
    )
    storage.servers = [original]
    let stack = makeStack(certificateProbe: MockCertificateProbe())

    let replaced = stack.lifecycle.replaceTrust(
      .pinned(sha256: "new-pin"),
      for: original.id,
      expectedURL: "https://other.local",
      expectedTrust: original.trust
    )

    #expect(!replaced)
    #expect(stack.registry.servers.first?.trust == .pinned(sha256: "old-pin"))
    #expect(storage.saveServersCallCount == 0)
  }

  @Test("replaceTrust refuses a trust mismatch")
  func replaceTrustRefusesTrustMismatch() {
    let original = ServerConfig(
      label: "Test",
      url: "https://test.local",
      version: .v6,
      trust: .pinned(sha256: "old-pin")
    )
    storage.servers = [original]
    let stack = makeStack(certificateProbe: MockCertificateProbe())

    let replaced = stack.lifecycle.replaceTrust(
      .system,
      for: original.id,
      expectedURL: original.url,
      expectedTrust: nil
    )

    #expect(!replaced)
    #expect(stack.registry.servers.first?.trust == .pinned(sha256: "old-pin"))
    #expect(storage.servers.first?.trust == .pinned(sha256: "old-pin"))
    #expect(storage.saveServersCallCount == 0)
  }

  @Test("replaceTrust keeps the saved decision when the client rebuild fails")
  func replaceTrustRebuildFailureKeepsDecision() {
    let original = ServerConfig(
      label: "Test",
      url: "https://test.local",
      version: .v6,
      trust: .pinned(sha256: "old-pin")
    )
    storage.servers = [original]
    storage.credentials[original.id] = "secret"
    let changes = LockedCounter()
    let stack = makeServerStack(
      connections: storage,
      clientFactory: clientFactory,
      versionDetector: versionDetector,
      certificateProbe: MockCertificateProbe(),
      persistentChangeHandler: { _ = changes.next() }
    )
    clientFactory.buildClientError = ServerError.unknown("build failed")
    defer { clientFactory.buildClientError = nil }

    let replaced = stack.lifecycle.replaceTrust(
      .pinned(sha256: "new-pin"),
      for: original.id,
      expectedURL: original.url,
      expectedTrust: original.trust
    )

    #expect(!replaced)
    #expect(stack.registry.servers.first?.trust == .pinned(sha256: "old-pin"))
    #expect(storage.servers.first?.trust == .pinned(sha256: "old-pin"))
    #expect(storage.saveServersCallCount == 0)
    #expect(changes.value == 0, "a failed replacement is not a persistent change")
  }

  @Test("replaceTrust refuses an unknown server")
  func replaceTrustRefusesUnknownServer() {
    let stack = makeStack(certificateProbe: MockCertificateProbe())

    let replaced = stack.lifecycle.replaceTrust(
      .pinned(sha256: "new-pin"),
      for: UUID(),
      expectedURL: "https://test.local",
      expectedTrust: nil
    )

    #expect(!replaced)
    #expect(storage.saveServersCallCount == 0)
  }

  @Test("replaceTrust refuses a plain-HTTP server")
  func replaceTrustRefusesHTTPServer() {
    let original = ServerConfig(label: "Test", url: "http://test.local", version: .v6)
    storage.servers = [original]
    let stack = makeStack(certificateProbe: MockCertificateProbe())

    let replaced = stack.lifecycle.replaceTrust(
      .pinned(sha256: "new-pin"),
      for: original.id,
      expectedURL: original.url,
      expectedTrust: original.trust
    )

    #expect(!replaced)
    #expect(stack.registry.servers.first?.trust == nil)
    #expect(storage.saveServersCallCount == 0)
  }

  @Test("replaceTrust refuses changes in recovery mode")
  func replaceTrustRefusesWhenChangesDisabled() {
    let original = ServerConfig(
      label: "Test",
      url: "https://test.local",
      version: .v6,
      trust: .pinned(sha256: "old-pin")
    )
    storage.servers = [original]
    let stack = makeStack(certificateProbe: MockCertificateProbe(), allowsServerChanges: false)

    let replaced = stack.lifecycle.replaceTrust(
      .pinned(sha256: "new-pin"),
      for: original.id,
      expectedURL: original.url,
      expectedTrust: original.trust
    )

    #expect(!replaced)
    #expect(stack.registry.servers.first?.trust == .pinned(sha256: "old-pin"))
    #expect(storage.saveServersCallCount == 0)
  }

  @Test("replaceTrust refuses changes after shutdown")
  func replaceTrustRefusesAfterClose() async {
    let original = ServerConfig(
      label: "Test",
      url: "https://test.local",
      version: .v6,
      trust: .pinned(sha256: "old-pin")
    )
    storage.servers = [original]
    let stack = makeStack(certificateProbe: MockCertificateProbe())
    await stack.lifecycle.closeAll()

    let replaced = stack.lifecycle.replaceTrust(
      .pinned(sha256: "new-pin"),
      for: original.id,
      expectedURL: original.url,
      expectedTrust: original.trust
    )

    #expect(!replaced)
    #expect(storage.saveServersCallCount == 0)
  }
}

/// Thread-safe attempt counter for probe handlers.
private final class LockedCounter: @unchecked Sendable {
  private let lock = NSLock()
  private var count = 0

  func next() -> Int {
    lock.withLock {
      count += 1
      return count
    }
  }

  var value: Int {
    lock.withLock { count }
  }
}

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
    certificateProbe: any CertificateProbing
  ) -> ServerStack {
    makeServerStack(
      connections: storage,
      clientFactory: clientFactory,
      versionDetector: versionDetector,
      urlSessionFactory: urlSessionFactory,
      certificateProbe: certificateProbe
    )
  }

  // MARK: - addServer

  @Test("addServer pins an HTTPS server from the probe")
  func addServerPinsHTTPS() async throws {
    let probe = MockCertificateProbe()
    probe.untrustedCertificateSHA256Stub = .success("abc123")
    let factory = MockURLSessionFactory()
    let stack = makeStack(urlSessionFactory: factory, certificateProbe: probe)

    try await stack.lifecycle.addServer(label: "Test", url: "https://test.local", credential: "secret")

    let config = try #require(stack.registry.servers.first)
    #expect(config.trust == .pinned(sha256: "abc123"))
    #expect(storage.servers.first?.trust == .pinned(sha256: "abc123"))
    #expect(probe.untrustedCertificateSHA256CallCount == 1)
    #expect(probe.untrustedCertificateSHA256LastURL?.host == "test.local")
    // The detection session and the client session both carry the probed pin.
    #expect(factory.pinnedCertificateSHA256History == ["abc123", "abc123"])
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

  // MARK: - updateServer

  @Test("updateServer clears the old trust and re-probes when the URL changes")
  func updateServerRepinsOnURLChange() async throws {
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
    let stack = makeStack(urlSessionFactory: factory, certificateProbe: probe)

    let updated = stack.lifecycle.updateServer(
      id: original.id,
      label: nil,
      url: "https://new.local",
      credential: nil
    )

    #expect(updated)
    #expect(stack.registry.servers.first?.trust == nil, "the old trust is cleared synchronously")

    await waitUntil { stack.registry.servers.first?.trust == .pinned(sha256: "new-pin") }

    #expect(storage.servers.first?.trust == .pinned(sha256: "new-pin"))
    #expect(probe.untrustedCertificateSHA256CallCount == 1)
    #expect(probe.untrustedCertificateSHA256LastURL?.host == "new.local")
    #expect(factory.lastHost == "new.local")
    #expect(factory.lastPinnedCertificateSHA256 == "new-pin")
  }

  @Test("updateServer retries a failed probe after a URL change")
  func updateServerRetriesFailedProbe() async {
    let original = ServerConfig(
      label: "Test",
      url: "https://old.local",
      version: .v6,
      trust: .pinned(sha256: "old-pin")
    )
    storage.servers = [original]
    let attempts = LockedCounter()
    let probe = MockCertificateProbe()
    probe.untrustedCertificateSHA256Handler = { _ in
      if attempts.next() == 1 {
        throw ServerError.network("temporary")
      }
      return "new-pin"
    }
    let stack = makeStack(certificateProbe: probe)

    let updated = stack.lifecycle.updateServer(
      id: original.id,
      label: nil,
      url: "https://new.local",
      credential: nil
    )

    #expect(updated)
    await waitUntil { stack.registry.servers.first?.trust == .pinned(sha256: "new-pin") }
    #expect(attempts.value == 2, "the transient probe failure is retried")
    #expect(storage.servers.first?.trust == .pinned(sha256: "new-pin"))
  }

  @Test("updateServer leaves no trust when every probe attempt fails")
  func updateServerProbeFailureLeavesNoTrust() async {
    let original = ServerConfig(
      label: "Test",
      url: "https://old.local",
      version: .v6,
      trust: .pinned(sha256: "old-pin")
    )
    storage.servers = [original]
    let probe = MockCertificateProbe()
    probe.untrustedCertificateSHA256Stub = .failure(ServerError.network("unreachable"))
    let stack = makeStack(certificateProbe: probe)

    let updated = stack.lifecycle.updateServer(
      id: original.id,
      label: nil,
      url: "https://new.local",
      credential: nil
    )

    #expect(updated)
    await settle()
    #expect(stack.registry.servers.first?.trust == nil)
    #expect(storage.servers.first?.trust == nil)
    #expect(probe.untrustedCertificateSHA256CallCount == 3)
  }

  @Test("updateServer probes an unprobed HTTPS server when the URL is unchanged")
  func updateServerProbesUnprobedHTTPS() async {
    let original = ServerConfig(label: "Test", url: "https://test.local", version: .v6)
    storage.servers = [original]
    let probe = MockCertificateProbe()
    probe.untrustedCertificateSHA256Stub = .success("new-pin")
    let stack = makeStack(certificateProbe: probe)

    let updated = stack.lifecycle.updateServer(
      id: original.id,
      label: "Renamed",
      url: "https://test.local",
      credential: nil
    )

    #expect(updated)
    await waitUntil { stack.registry.servers.first?.trust == .pinned(sha256: "new-pin") }
    #expect(probe.untrustedCertificateSHA256CallCount == 1)
    #expect(probe.untrustedCertificateSHA256LastURL?.host == "test.local")
    #expect(storage.servers.first?.trust == .pinned(sha256: "new-pin"))
  }

  @Test("updateServer keeps a pinned trust and does not probe when the URL is unchanged")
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
    let stack = makeStack(certificateProbe: probe)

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
  }

  @Test("updateServer keeps system trust and does not probe on a metadata edit")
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
    let stack = makeStack(certificateProbe: probe)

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
  }

  // MARK: - Stale probes

  @Test("a probe for an abandoned URL does not save its trust decision")
  func staleURLChangeProbeIsNotSaved() async {
    let original = ServerConfig(label: "Test", url: "https://a.local", version: .v6)
    storage.servers = [original]
    let gate = CallGate()
    let probe = MockCertificateProbe()
    probe.untrustedCertificateSHA256Handler = { url in
      await gate.wait()
      return "pin-\(url.host ?? "unknown")"
    }
    let stack = makeStack(certificateProbe: probe)

    let first = stack.lifecycle.updateServer(
      id: original.id,
      label: nil,
      url: "https://b.local",
      credential: nil
    )
    #expect(first)
    await waitUntil { gate.waitingCount == 1 }

    // Move to a plain-HTTP URL while the probe is pending, so no second probe starts.
    let second = stack.lifecycle.updateServer(
      id: original.id,
      label: nil,
      url: "http://c.local",
      credential: nil
    )
    #expect(second)
    gate.releaseAll()
    await settle()

    #expect(stack.registry.servers.first?.trust == nil)
    #expect(storage.servers.first?.trust == nil)
    #expect(probe.untrustedCertificateSHA256CallCount == 1)
  }

  @Test("a legacy probe for an abandoned URL does not save its trust decision")
  func staleLegacyProbeIsNotSaved() async {
    let original = ServerConfig(label: "Test", url: "https://a.local", version: .v6)
    storage.servers = [original]
    let gate = CallGate()
    let probe = MockCertificateProbe()
    probe.untrustedCertificateSHA256Handler = { url in
      await gate.wait()
      return "pin-\(url.host ?? "unknown")"
    }
    let stack = makeStack(certificateProbe: probe)

    let pinning = Task { await stack.lifecycle.pinLegacyServers() }
    await waitUntil { gate.waitingCount == 1 }

    let updated = stack.lifecycle.updateServer(
      id: original.id,
      label: nil,
      url: "http://c.local",
      credential: nil
    )
    #expect(updated)
    gate.releaseAll()
    await pinning.value

    #expect(stack.registry.servers.first?.trust == nil)
    #expect(storage.servers.first?.trust == nil)
    #expect(probe.untrustedCertificateSHA256CallCount == 1)
  }

  @Test("an older probe cannot replace trust saved later for the same URL")
  func staleSameURLProbeDoesNotReplaceNewerTrust() async {
    let original = ServerConfig(label: "Test", url: "https://a.local", version: .v6)
    storage.servers = [original]
    let firstProbeGate = CallGate()
    let secondProbeGate = CallGate()
    let aProbeCount = LockedCounter()
    let probe = MockCertificateProbe()
    probe.untrustedCertificateSHA256Handler = { url in
      guard url.host == "a.local" else { return "b-pin" }
      if aProbeCount.next() == 1 {
        await firstProbeGate.wait()
        return "x-pin"
      }
      await secondProbeGate.wait()
      return "y-pin"
    }
    let stack = makeStack(certificateProbe: probe)

    // Probe A and hold it, then edit A → B → A. The B probe returns at once,
    // but its URL no longer matches when it tries to persist.
    #expect(
      stack.lifecycle.updateServer(
        id: original.id,
        label: "First",
        url: "https://a.local",
        credential: nil
      ))
    await waitUntil { firstProbeGate.waitingCount == 1 }

    #expect(
      stack.lifecycle.updateServer(
        id: original.id,
        label: "Second",
        url: "https://b.local",
        credential: nil
      ))
    #expect(
      stack.lifecycle.updateServer(
        id: original.id,
        label: "Third",
        url: "https://a.local",
        credential: nil
      ))
    await waitUntil { secondProbeGate.waitingCount == 1 }

    secondProbeGate.releaseAll()
    await waitUntil { stack.registry.servers.first?.trust == .pinned(sha256: "y-pin") }

    firstProbeGate.releaseAll()
    await settle()

    #expect(stack.registry.servers.first?.trust == .pinned(sha256: "y-pin"))
    #expect(storage.servers.first?.trust == .pinned(sha256: "y-pin"))
  }

  @Test("an older probe cannot fill trust when the URL returns to its value")
  func supersededProbeIsNotSavedWhenURLReturnsToSameValue() async {
    let original = ServerConfig(label: "Test", url: "https://b.local", version: .v6)
    storage.servers = [original]
    let firstProbeGate = CallGate()
    let newestProbeGate = CallGate()
    let aProbeCount = LockedCounter()
    let probe = MockCertificateProbe()
    probe.untrustedCertificateSHA256Handler = { url in
      guard url.host == "a.local" else { return "b-pin" }
      if aProbeCount.next() == 1 {
        await firstProbeGate.wait()
        return "x-pin"
      }
      await newestProbeGate.wait()
      return "y-pin"
    }
    let stack = makeStack(certificateProbe: probe)

    // Start probe P1 for A from a URL edit B → A, and hold it.
    #expect(
      stack.lifecycle.updateServer(
        id: original.id,
        label: nil,
        url: "https://a.local",
        credential: nil
      ))
    await waitUntil { firstProbeGate.waitingCount == 1 }

    // Edit A → B → A while P1 is in flight: P2 (B) and P3 (A) start.
    #expect(
      stack.lifecycle.updateServer(
        id: original.id,
        label: nil,
        url: "https://b.local",
        credential: nil
      ))
    #expect(
      stack.lifecycle.updateServer(
        id: original.id,
        label: nil,
        url: "https://a.local",
        credential: nil
      ))
    await waitUntil { newestProbeGate.waitingCount == 1 }

    // P1 finishes first: its URL matches again, but its generation is stale.
    firstProbeGate.releaseAll()
    await settle()

    #expect(stack.registry.servers.first?.trust == nil)
    #expect(storage.servers.first?.trust == nil)

    // The newest probe for A still fills the decision.
    newestProbeGate.releaseAll()
    await waitUntil { stack.registry.servers.first?.trust == .pinned(sha256: "y-pin") }
    #expect(storage.servers.first?.trust == .pinned(sha256: "y-pin"))
  }

  @Test("an older legacy probe cannot fill trust when the URL returns to its value")
  func supersededLegacyProbeIsNotSavedWhenURLReturnsToSameValue() async {
    let original = ServerConfig(label: "Test", url: "https://a.local", version: .v6)
    storage.servers = [original]
    let launchProbeGate = CallGate()
    let editProbeGate = CallGate()
    let aProbeCount = LockedCounter()
    let probe = MockCertificateProbe()
    probe.untrustedCertificateSHA256Handler = { url in
      guard url.host == "a.local" else { return "b-pin" }
      if aProbeCount.next() == 1 {
        await launchProbeGate.wait()
        return "x-pin"
      }
      await editProbeGate.wait()
      return "y-pin"
    }
    let stack = makeStack(certificateProbe: probe)

    // The launch probe starts first and is held.
    let pinning = Task { await stack.lifecycle.pinLegacyServers() }
    await waitUntil { launchProbeGate.waitingCount == 1 }

    // Edit A → B → A while the launch probe is in flight.
    #expect(
      stack.lifecycle.updateServer(
        id: original.id,
        label: nil,
        url: "https://b.local",
        credential: nil
      ))
    #expect(
      stack.lifecycle.updateServer(
        id: original.id,
        label: nil,
        url: "https://a.local",
        credential: nil
      ))
    await waitUntil { editProbeGate.waitingCount == 1 }

    // The launch probe finishes first, but its generation is stale.
    launchProbeGate.releaseAll()
    await pinning.value

    #expect(stack.registry.servers.first?.trust == nil)
    #expect(storage.servers.first?.trust == nil)

    // The edit's probe still fills the decision.
    editProbeGate.releaseAll()
    await waitUntil { stack.registry.servers.first?.trust == .pinned(sha256: "y-pin") }
    #expect(storage.servers.first?.trust == .pinned(sha256: "y-pin"))
  }

  @Test("a metadata-only edit keeps the probe generation")
  func metadataOnlyEditDoesNotInvalidateProbe() async {
    let original = ServerConfig(label: "Test", url: "https://a.local", version: .v6)
    storage.servers = [original]
    let firstProbeGate = CallGate()
    let secondProbeGate = CallGate()
    let aProbeCount = LockedCounter()
    let probe = MockCertificateProbe()
    probe.untrustedCertificateSHA256Handler = { _ in
      if aProbeCount.next() == 1 {
        await firstProbeGate.wait()
        return "x-pin"
      }
      await secondProbeGate.wait()
      return "y-pin"
    }
    let stack = makeStack(certificateProbe: probe)

    #expect(
      stack.lifecycle.updateServer(
        id: original.id,
        label: "First",
        url: "https://a.local",
        credential: nil
      ))
    await waitUntil { firstProbeGate.waitingCount == 1 }

    // A metadata edit keeps the URL, so the in-flight probe stays valid.
    #expect(
      stack.lifecycle.updateServer(
        id: original.id,
        label: "Second",
        url: "https://a.local",
        credential: nil
      ))
    await waitUntil { secondProbeGate.waitingCount == 1 }

    firstProbeGate.releaseAll()
    await waitUntil { stack.registry.servers.first?.trust == .pinned(sha256: "x-pin") }
    #expect(storage.servers.first?.trust == .pinned(sha256: "x-pin"))

    secondProbeGate.releaseAll()
    await settle()
    #expect(stack.registry.servers.first?.trust == .pinned(sha256: "x-pin"))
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

  // MARK: - pinLegacyServers

  @Test("pinLegacyServers fills only unprobed HTTPS servers")
  func pinLegacyFillsOnlyUnprobedHTTPS() async {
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
    let stack = makeStack(certificateProbe: probe)

    await stack.lifecycle.pinLegacyServers()

    #expect(probe.untrustedCertificateSHA256CallCount == 1)
    #expect(probe.untrustedCertificateSHA256LastURL?.host == "unprobed.local")
    #expect(stack.registry.servers.first { $0.id == unprobed.id }?.trust == .pinned(sha256: "new-pin"))
    #expect(stack.registry.servers.first { $0.id == plainHTTP.id }?.trust == nil)
    #expect(stack.registry.servers.first { $0.id == systemTrusted.id }?.trust == .system)
    #expect(stack.registry.servers.first { $0.id == pinned.id }?.trust == .pinned(sha256: "keep-me"))
    #expect(storage.servers.first { $0.id == unprobed.id }?.trust == .pinned(sha256: "new-pin"))
  }

  @Test("pinLegacyServers stores system trust for a system-trusted certificate")
  func pinLegacyStoresSystemTrust() async {
    let config = ServerConfig(label: "Test", url: "https://test.local", version: .v6)
    storage.servers = [config]
    let probe = MockCertificateProbe()
    probe.untrustedCertificateSHA256Stub = .success(nil)
    let stack = makeStack(certificateProbe: probe)

    await stack.lifecycle.pinLegacyServers()

    #expect(stack.registry.servers.first?.trust == .system)
    #expect(storage.servers.first?.trust == .system)
    #expect(probe.untrustedCertificateSHA256CallCount == 1)
  }

  @Test("pinLegacyServers skips an unreachable server")
  func pinLegacySkipsProbeFailure() async {
    let config = ServerConfig(label: "Test", url: "https://test.local", version: .v6)
    storage.servers = [config]
    let probe = MockCertificateProbe()
    probe.untrustedCertificateSHA256Stub = .failure(ServerError.network("unreachable"))
    let stack = makeStack(certificateProbe: probe)

    await stack.lifecycle.pinLegacyServers()

    #expect(stack.registry.servers.first?.trust == nil)
    #expect(storage.servers.first?.trust == nil)
    #expect(storage.saveServersCallCount == 0)
  }
}

/// Thread-safe attempt counter for retry handlers.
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

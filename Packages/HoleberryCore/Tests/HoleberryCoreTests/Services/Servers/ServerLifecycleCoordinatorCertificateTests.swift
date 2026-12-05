import Foundation
import HoleberryCoreTestSupport
import Testing

@testable import HoleberryCore

@MainActor
@Suite("ServerLifecycleCoordinator certificate pinning")
struct ServerLifecycleCoordinatorCertificateTests {
  private let storage = MockConnectionStore()
  private let clientFactory = MockPiholeClientFactory()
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
    #expect(config.certificateSHA256 == "abc123")
    #expect(storage.servers.first?.certificateSHA256 == "abc123")
    #expect(probe.untrustedCertificateSHA256CallCount == 1)
    #expect(probe.untrustedCertificateSHA256LastURL?.host == "test.local")
    // The detection session and the client session both carry the probed pin.
    #expect(factory.pinnedCertificateSHA256History == ["abc123", "abc123"])
  }

  @Test("addServer stores no pin when the system trusts the certificate")
  func addServerStoresNoPinWhenSystemTrusted() async throws {
    let probe = MockCertificateProbe()
    probe.untrustedCertificateSHA256Stub = .success(nil)
    let stack = makeStack(certificateProbe: probe)

    try await stack.lifecycle.addServer(label: "Test", url: "https://test.local", credential: "secret")

    #expect(stack.registry.servers.first?.certificateSHA256 == nil)
    #expect(storage.servers.first?.certificateSHA256 == nil)
    #expect(probe.untrustedCertificateSHA256CallCount == 1)
  }

  @Test("addServer does not probe an HTTP server")
  func addServerSkipsHTTP() async throws {
    let probe = MockCertificateProbe()
    probe.untrustedCertificateSHA256Stub = .success("abc123")
    let stack = makeStack(certificateProbe: probe)

    try await stack.lifecycle.addServer(label: "Test", url: "http://test.local", credential: "secret")

    #expect(stack.registry.servers.first?.certificateSHA256 == nil)
    #expect(probe.untrustedCertificateSHA256CallCount == 0)
  }

  // MARK: - updateServer

  @Test("updateServer clears the old pin and re-probes when the URL changes")
  func updateServerRepinsOnURLChange() async throws {
    let original = ServerConfig(
      label: "Test",
      url: "https://old.local",
      version: .v6,
      certificateSHA256: "old-pin"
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
    #expect(stack.registry.servers.first?.certificateSHA256 == nil, "the old pin is cleared synchronously")

    await waitUntil { stack.registry.servers.first?.certificateSHA256 == "new-pin" }

    #expect(storage.servers.first?.certificateSHA256 == "new-pin")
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
      certificateSHA256: "old-pin"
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
    await waitUntil { stack.registry.servers.first?.certificateSHA256 == "new-pin" }
    #expect(attempts.value == 2, "the transient probe failure is retried")
    #expect(storage.servers.first?.certificateSHA256 == "new-pin")
  }

  @Test("updateServer leaves no pin when every probe attempt fails")
  func updateServerProbeFailureLeavesNoPin() async {
    let original = ServerConfig(
      label: "Test",
      url: "https://old.local",
      version: .v6,
      certificateSHA256: "old-pin"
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
    #expect(stack.registry.servers.first?.certificateSHA256 == nil)
    #expect(storage.servers.first?.certificateSHA256 == nil)
    #expect(probe.untrustedCertificateSHA256CallCount == 3)
  }

  @Test("updateServer probes an unpinned HTTPS server when the URL is unchanged")
  func updateServerProbesUnpinnedHTTPS() async {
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
    await waitUntil { stack.registry.servers.first?.certificateSHA256 == "new-pin" }
    #expect(probe.untrustedCertificateSHA256CallCount == 1)
    #expect(probe.untrustedCertificateSHA256LastURL?.host == "test.local")
    #expect(storage.servers.first?.certificateSHA256 == "new-pin")
  }

  @Test("updateServer keeps the pin and does not probe when the URL is unchanged")
  func updateServerKeepsPinWhenURLUnchanged() async {
    let original = ServerConfig(
      label: "Test",
      url: "https://test.local",
      version: .v6,
      certificateSHA256: "old-pin"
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
    #expect(stack.registry.servers.first?.certificateSHA256 == "old-pin")
    #expect(storage.servers.first?.certificateSHA256 == "old-pin")
    #expect(probe.untrustedCertificateSHA256CallCount == 0)
  }

  // MARK: - Stale probes

  @Test("a probe for an abandoned URL does not save its pin")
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

    #expect(stack.registry.servers.first?.certificateSHA256 == nil)
    #expect(storage.servers.first?.certificateSHA256 == nil)
    #expect(probe.untrustedCertificateSHA256CallCount == 1)
  }

  @Test("a legacy probe for an abandoned URL does not save its pin")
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

    #expect(stack.registry.servers.first?.certificateSHA256 == nil)
    #expect(storage.servers.first?.certificateSHA256 == nil)
    #expect(probe.untrustedCertificateSHA256CallCount == 1)
  }

  // MARK: - pinLegacyServers

  @Test("pinLegacyServers pins only unpinned HTTPS servers")
  func pinLegacyPinsOnlyUnpinnedHTTPS() async {
    let unpinned = ServerConfig(label: "Unpinned", url: "https://unpinned.local", version: .v6)
    let plainHTTP = ServerConfig(label: "Plain", url: "http://plain.local", version: .v6)
    let pinned = ServerConfig(
      label: "Pinned",
      url: "https://pinned.local",
      version: .v6,
      certificateSHA256: "keep-me"
    )
    storage.servers = [unpinned, plainHTTP, pinned]
    let probe = MockCertificateProbe()
    probe.untrustedCertificateSHA256Stub = .success("new-pin")
    let stack = makeStack(certificateProbe: probe)

    await stack.lifecycle.pinLegacyServers()

    #expect(probe.untrustedCertificateSHA256CallCount == 1)
    #expect(probe.untrustedCertificateSHA256LastURL?.host == "unpinned.local")
    #expect(stack.registry.servers.first { $0.id == unpinned.id }?.certificateSHA256 == "new-pin")
    #expect(stack.registry.servers.first { $0.id == plainHTTP.id }?.certificateSHA256 == nil)
    #expect(stack.registry.servers.first { $0.id == pinned.id }?.certificateSHA256 == "keep-me")
    #expect(storage.servers.first { $0.id == unpinned.id }?.certificateSHA256 == "new-pin")
  }

  @Test("pinLegacyServers skips an unreachable server")
  func pinLegacySkipsProbeFailure() async {
    let config = ServerConfig(label: "Test", url: "https://test.local", version: .v6)
    storage.servers = [config]
    let probe = MockCertificateProbe()
    probe.untrustedCertificateSHA256Stub = .failure(ServerError.network("unreachable"))
    let stack = makeStack(certificateProbe: probe)

    await stack.lifecycle.pinLegacyServers()

    #expect(stack.registry.servers.first?.certificateSHA256 == nil)
    #expect(storage.saveServersCallCount == 0)
  }

  @Test("pinLegacyServers stores nothing when the certificate is system-trusted")
  func pinLegacyStoresNothingForSystemTrusted() async {
    let config = ServerConfig(label: "Test", url: "https://test.local", version: .v6)
    storage.servers = [config]
    let probe = MockCertificateProbe()
    probe.untrustedCertificateSHA256Stub = .success(nil)
    let stack = makeStack(certificateProbe: probe)

    await stack.lifecycle.pinLegacyServers()

    #expect(stack.registry.servers.first?.certificateSHA256 == nil)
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

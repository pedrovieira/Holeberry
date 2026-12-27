import Foundation
import HoleberryCoreTestSupport
import Testing

@testable import HoleberryCore

/// Opt-in TLS scenarios against the dedicated `pihole-v6-tls` lane.
///
/// Serialized because the rotation scenario replaces the certificate the
/// container serves, and every scenario reads that shared state.
@Suite(
  "TLS certificate pinning",
  .serialized,
  .enabled(if: IntegrationEnvironment.isEnabled),
  .enabled(if: IntegrationEnvironment.isSelected(.v6))
)
@MainActor
struct PiholeTLSTests {
  @Test("v6 HTTPS certificate probe")
  func v6HTTPSProbe() async throws {
    let baseURL = try IntegrationEnvironment.v6HTTPSURL()
    let fingerprint = try #require(
      try await ConcreteCertificateProbe().untrustedCertificateSHA256(for: baseURL)
    )

    #expect(fingerprint.count == 64)
    #expect(fingerprint == fingerprint.lowercased())
    #expect(fingerprint.allSatisfy { $0.isHexDigit })
  }

  @Test("v6 HTTPS accepts the probed pin")
  func v6HTTPSAcceptsProbedPin() async throws {
    let baseURL = try IntegrationEnvironment.v6HTTPSURL()
    let pin = try #require(
      try await ConcreteCertificateProbe().untrustedCertificateSHA256(for: baseURL)
    )
    let session = ConcreteURLSessionFactory().makeSession(
      configuration: .ephemeral,
      host: baseURL.host,
      pinnedCertificateSHA256: pin
    )
    defer { session.invalidateAndCancel() }

    let (data, response) = try await session.data(
      for: URLRequest(url: baseURL.appendingPathComponent("/api/info/login"))
    )

    let httpResponse = try #require(response as? HTTPURLResponse)
    #expect(httpResponse.statusCode == 200)
    #expect(!data.isEmpty)
  }

  @Test("v6 HTTPS probe sends no HTTP request")
  func v6HTTPSProbeSendsNoHTTPRequest() async throws {
    let baseURL = try IntegrationEnvironment.v6HTTPSURL()
    let pin = try #require(
      try await ConcreteCertificateProbe().untrustedCertificateSHA256(for: baseURL)
    )
    let session = ConcreteURLSessionFactory().makeSession(
      configuration: .ephemeral,
      host: baseURL.host,
      pinnedCertificateSHA256: pin
    )
    defer { session.invalidateAndCancel() }

    // Positive control: a real API request must add an `ACCESS:` line. If this
    // times out, the webserver log or `debug.api` setup is wrong, not the probe.
    let before = try await accessLineCount()
    _ = try await session.data(
      for: URLRequest(url: baseURL.appendingPathComponent("/api/info/login"))
    )
    try await pollUntil(
      timeout: .seconds(10),
      description: "an API request logs an ACCESS: line; the webserver log or debug.api is wrong, not the probe"
    ) {
      try await accessLineCount() > before
    }

    // The probe stops at the handshake, so it adds no line after the control.
    let baseline = try await accessLineCount()
    let fingerprint = try await ConcreteCertificateProbe().untrustedCertificateSHA256(for: baseURL)
    #expect(fingerprint != nil)

    try await Task.sleep(for: .seconds(2))

    #expect(try await accessLineCount() == baseline)
  }

  @Test("v6 HTTPS probe records the fingerprint on every call")
  func v6HTTPSProbeRecordsFingerprintOnEveryCall() async throws {
    let baseURL = try IntegrationEnvironment.v6HTTPSURL()
    let first = try #require(
      try await ConcreteCertificateProbe().untrustedCertificateSHA256(for: baseURL)
    )

    for _ in 1..<20 {
      let fingerprint = try #require(
        try await ConcreteCertificateProbe().untrustedCertificateSHA256(for: baseURL)
      )
      #expect(fingerprint == first)
    }
  }

  @Test("v6 HTTPS rejects a wrong pin")
  func v6HTTPSRejectsWrongPin() async throws {
    try await expectTLSRejection(
      baseURL: try IntegrationEnvironment.v6HTTPSURL(),
      pin: String(repeating: "0", count: 64)
    )
  }

  @Test("v6 HTTPS rejects a missing pin")
  func v6HTTPSRejectsMissingPin() async throws {
    try await expectTLSRejection(
      baseURL: try IntegrationEnvironment.v6HTTPSURL(),
      pin: nil
    )
  }

  @Test("v6 HTTPS addServer stores the confirmed pin")
  func v6HTTPSAddServerStoresPin() async throws {
    let baseURL = try IntegrationEnvironment.v6HTTPSURL()
    try await withIntegrationLifecycle { lifecycle, registry, keychain, defaults in
      // The UI probes first, asks the user, then passes the confirmed decision.
      let confirmedTrust = try await lifecycle.checkCertificate(url: baseURL.absoluteString)
      try await lifecycle.addServer(
        label: "v6 https",
        url: baseURL.absoluteString,
        credential: IntegrationEnvironment.v6Password,
        trust: confirmedTrust
      )

      let server = try #require(registry.servers.first)
      #expect(server.version == .v6)
      let trust = try #require(server.trust)
      guard case .pinned(let sha256) = trust else {
        Issue.record("the self-signed certificate must be pinned")
        return
      }
      #expect(sha256.count == 64)
      #expect(keychain.storedCount == 1)

      let persisted = ConcreteConnectionStore(
        serversSuite: defaults,
        keychain: keychain
      ).loadServers()
      #expect(persisted.first?.trust == .pinned(sha256: sha256))

      let isPasswordless = try await lifecycle.verifyCredential(
        id: server.id,
        credential: IntegrationEnvironment.v6Password
      )
      #expect(isPasswordless == false)

      #expect(lifecycle.deleteServer(id: server.id))
    }
  }

  /// The generated `cert-a.pem` is the exact certificate the lane serves.
  /// Skipped when the URL override points at some other endpoint.
  @Test(
    "v6 HTTPS serves the generated cert-a",
    .enabled(if: IntegrationEnvironment.usesGeneratedCertificates)
  )
  func v6HTTPSMatchesGeneratedCertA() async throws {
    let expected = try IntegrationEnvironment.certificateFingerprint(named: "cert-a.pem")
    let baseURL = try IntegrationEnvironment.v6HTTPSURL()

    try await withIntegrationLifecycle { lifecycle, _, _, _ in
      let trust = try await lifecycle.checkCertificate(url: baseURL.absoluteString)
      #expect(trust == .pinned(sha256: expected))
    }
  }

  /// The TLS redirect container serves `cert-a` on `127.0.0.1:18445` and sends
  /// every request to the Pi-hole HTTPS endpoint on `localhost`.
  @Test(
    "a redirect to an untrusted host names that host",
    .enabled(if: IntegrationEnvironment.usesGeneratedCertificates)
  )
  func redirectToUntrustedHostNamesHost() async throws {
    let expected = try IntegrationEnvironment.certificateFingerprint(named: "cert-a.pem")
    let url = IntegrationEnvironment.v6RedirectBaseURL.absoluteString

    try await withIntegrationLifecycle { lifecycle, registry, _, _ in
      let trust = try await lifecycle.checkCertificate(url: url)
      #expect(trust == .pinned(sha256: expected))
      await #expect(throws: ServerError.tlsUntrusted(host: "localhost")) {
        try await lifecycle.addServer(
          label: "redirect",
          url: url,
          credential: IntegrationEnvironment.v6Password,
          trust: trust
        )
      }
      #expect(registry.servers.isEmpty)
    }
  }

  /// Replacing the served certificate must reject the old pin, probe the new
  /// fingerprint, and accept it only after `replaceTrust` stores it.
  @Test(
    "v6 HTTPS certificate rotation requires a new pin",
    .enabled(if: IntegrationEnvironment.usesGeneratedCertificates)
  )
  func v6HTTPSCertificateRotation() async throws {
    let baseURL = try IntegrationEnvironment.v6HTTPSURL()
    let fingerprintA = try IntegrationEnvironment.certificateFingerprint(named: "cert-a.pem")
    let fingerprintB = try IntegrationEnvironment.certificateFingerprint(named: "cert-b.pem")
    #expect(fingerprintA != fingerprintB, "the two generated certificates must differ")

    do {
      try await withIntegrationLifecycle { lifecycle, registry, keychain, defaults in
        try await lifecycle.addServer(
          label: "v6 https rotation",
          url: baseURL.absoluteString,
          credential: IntegrationEnvironment.v6Password,
          trust: .pinned(sha256: fingerprintA)
        )
        let server = try #require(registry.servers.first)
        #expect(server.trust == .pinned(sha256: fingerprintA))

        // Reads go through the installed handle, so a stale client (old pin)
        // fails here even when the saved configuration looks right.
        let serverOperator = ServerOperator(
          registry: registry,
          connections: ConcreteConnectionStore(serversSuite: defaults, keychain: keychain)
        )

        // A read through the installed connection succeeds while cert-a is served.
        let beforeRotation = try #require(await serverOperator.checkServer(id: server.id))
        guard case .success(let status) = beforeRotation else {
          Issue.record("expected a successful read before rotation, got \(beforeRotation)")
          return
        }
        #expect(status == .enabled)

        try await IntegrationEnvironment.activateTLSCertificate(
          named: "cert-b.pem",
          expectedFingerprint: fingerprintB
        )

        // The installed client is still pinned to cert-a, so the next read is rejected.
        let rotated = try #require(await serverOperator.checkServer(id: server.id))
        guard case .failure(let rejection) = rotated else {
          Issue.record("a rotated certificate must fail a read pinned to the old one")
          return
        }
        #expect(rejection == .tlsUntrusted(host: baseURL.host))
        #expect(ServerCheckFailure.classify(rejection) == .certificateRejected(host: baseURL.host))

        let probed = try await lifecycle.checkCertificate(url: baseURL.absoluteString)
        #expect(probed == .pinned(sha256: fingerprintB))

        #expect(
          lifecycle.replaceTrust(
            .pinned(sha256: fingerprintB),
            for: server.id,
            expectedURL: server.url,
            expectedTrust: .pinned(sha256: fingerprintA)
          )
        )

        // replaceTrust must swap the installed client, not only the saved config.
        let afterRepin = try #require(await serverOperator.checkServer(id: server.id))
        guard case .success(let rePinnedStatus) = afterRepin else {
          Issue.record("expected a successful read after replaceTrust, got \(afterRepin)")
          return
        }
        #expect(rePinnedStatus == .enabled)
      }
    } catch {
      let operationError = error
      do {
        try await IntegrationEnvironment.activateTLSCertificate(
          named: "cert-a.pem",
          expectedFingerprint: fingerprintA
        )
      } catch {
        throw IntegrationOperationFailure(operation: operationError, cleanup: error)
      }
      throw operationError
    }

    // Leave the shared lane on cert-a for the other scenarios and later runs.
    try await IntegrationEnvironment.activateTLSCertificate(
      named: "cert-a.pem",
      expectedFingerprint: fingerprintA
    )
  }

  /// Asserts the self-signed certificate is rejected without a matching pin.
  private func expectTLSRejection(baseURL: URL, pin: String?) async throws {
    let session = ConcreteURLSessionFactory().makeSession(
      configuration: .ephemeral,
      host: baseURL.host,
      pinnedCertificateSHA256: pin
    )
    defer { session.invalidateAndCancel() }

    do {
      _ = try await session.data(
        for: URLRequest(url: baseURL.appendingPathComponent("/api/info/login"))
      )
      Issue.record("the self-signed certificate must be rejected")
    } catch let error as URLError {
      let tlsCodes: [URLError.Code] = [
        .serverCertificateUntrusted,
        .serverCertificateHasBadDate,
        .serverCertificateHasUnknownRoot,
        .serverCertificateNotYetValid
      ]
      #expect(tlsCodes.contains(error.code), "unexpected URLError code: \(error.code)")
    } catch {
      Issue.record("expected a URLError, got \(error)")
    }
  }

  /// Counts the TLS lane's per-request `ACCESS:` lines (`FTLCONF_debug_api`).
  private func accessLineCount() async throws -> Int {
    let output = try await ContainerCLI().run(
      .v6TLS,
      "sh",
      "-c",
      "grep -c 'ACCESS:' /var/log/pihole/webserver.log || true"
    )
    return try #require(Int(output.trimmingCharacters(in: .whitespacesAndNewlines)))
  }
}

import Foundation
import Network
import Security
import Testing
import os

@testable import HoleberryCore

@Suite("CertificateProbe")
struct CertificateProbeTests {
  @Test("HTTP URLs return nil without probing")
  func httpReturnsNil() async throws {
    let url = try #require(URL(string: "http://127.0.0.1:1"))

    let fingerprint = try await ConcreteCertificateProbe().untrustedCertificateSHA256(for: url)

    #expect(fingerprint == nil)
  }

  @Test("A caller cancellation outranks a recorded rejected-certificate outcome")
  func callerCancellationOutranksRecordedOutcome() {
    let outcome = CertificateProbeOutcome(systemTrusted: false, leafSHA256: "pinned")

    #expect(throws: CancellationError.self) {
      try CertificateProbeResult.fingerprint(
        callerCancelled: true,
        outcome: outcome,
        transportError: nil
      )
    }
  }

  @Test("A caller cancellation outranks a transport failure")
  func callerCancellationOutranksTransportFailure() {
    #expect(throws: CancellationError.self) {
      try CertificateProbeResult.fingerprint(
        callerCancelled: true,
        outcome: nil,
        transportError: URLError(.cancelled)
      )
    }
  }

  @Test("The probe's own cancellation keeps a recorded outcome")
  func ownCancellationKeepsRecordedOutcome() throws {
    let outcome = CertificateProbeOutcome(systemTrusted: false, leafSHA256: "pinned")

    let fingerprint = try CertificateProbeResult.fingerprint(
      callerCancelled: false,
      outcome: outcome,
      transportError: URLError(.cancelled)
    )

    #expect(fingerprint == "pinned")
  }

  @Test("Without an outcome and without an error the result is nil")
  func noOutcomeAndNoErrorReturnsNil() throws {
    let fingerprint = try CertificateProbeResult.fingerprint(
      callerCancelled: false,
      outcome: nil,
      transportError: nil
    )

    #expect(fingerprint == nil)
  }

  @Test("A recorded rejected-certificate outcome outranks a later transport failure")
  func rejectedOutcomeOutranksTransportFailure() throws {
    let outcome = CertificateProbeOutcome(systemTrusted: false, leafSHA256: "pinned")

    let fingerprint = try CertificateProbeResult.fingerprint(
      outcome: outcome,
      transportError: URLError(.cannotParseResponse)
    )

    #expect(fingerprint == "pinned")
  }

  @Test("A recorded system-trusted outcome returns nil despite a transport failure")
  func trustedOutcomeOutranksTransportFailure() throws {
    let outcome = CertificateProbeOutcome(systemTrusted: true, leafSHA256: "pinned")

    let fingerprint = try CertificateProbeResult.fingerprint(
      outcome: outcome,
      transportError: URLError(.timedOut)
    )

    #expect(fingerprint == nil)
  }

  @Test("Without a recorded outcome a TLS failure maps to tlsUntrusted")
  func tlsFailureWithoutOutcomeThrows() {
    #expect(throws: ServerError.tlsUntrusted(host: nil)) {
      try CertificateProbeResult.fingerprint(
        outcome: nil,
        transportError: URLError(.serverCertificateUntrusted)
      )
    }
  }

  @Test("A caller cancellation during a stalled TLS handshake throws promptly")
  func callerCancellationDuringStalledHandshakeThrowsPromptly() async throws {
    let clientHelloReceived = OSAllocatedUnfairLock(initialState: false)
    let tornDown = OSAllocatedUnfairLock(initialState: false)
    let acceptedConnections = OSAllocatedUnfairLock<[NWConnection]>(initialState: [])
    let listenerQueue = DispatchQueue(label: "CertificateProbeTests.listener")
    // Loopback only, so the macOS firewall never prompts for incoming
    // connections.
    let parameters = NWParameters.tcp
    parameters.requiredLocalEndpoint = .hostPort(host: "127.0.0.1", port: .any)
    let listener = try NWListener(using: parameters)
    listener.newConnectionHandler = { connection in
      if tornDown.withLock({ $0 }) {
        connection.cancel()
        return
      }
      acceptedConnections.withLock { $0.append(connection) }
      connection.start(queue: listenerQueue)
      // Reading the first TLS record proves the handshake started. Sending
      // nothing back stalls it after the ClientHello.
      connection.receive(minimumIncompleteLength: 1, maximumLength: 65_536) { data, _, _, _ in
        guard let data, !data.isEmpty else { return }
        clientHelloReceived.withLock { $0 = true }
      }
    }
    defer {
      // Cancel on the listener queue so a late newConnectionHandler callback
      // cannot add a connection after the list is read.
      listenerQueue.sync {
        tornDown.withLock { $0 = true }
        listener.cancel()
        for connection in acceptedConnections.withLock({ $0 }) {
          connection.cancel()
        }
      }
    }

    let readyPort = OSAllocatedUnfairLock<UInt16?>(initialState: nil)
    let listenerFailure = OSAllocatedUnfairLock<String?>(initialState: nil)
    listener.stateUpdateHandler = { state in
      switch state {
      case .ready:
        readyPort.withLock { $0 = listener.port?.rawValue }
      case .failed(let error):
        listenerFailure.withLock { $0 = String(describing: error) }
      default:
        break
      }
    }
    listener.start(queue: listenerQueue)

    try await pollUntil(timeout: .seconds(2), description: "Listener did not become ready") {
      readyPort.withLock { $0 } != nil || listenerFailure.withLock { $0 } != nil
    }
    if let failure = listenerFailure.withLock({ $0 }) {
      throw WaitTimeout(description: "Listener failed: \(failure)")
    }
    let port = try #require(readyPort.withLock { $0 })
    let url = try #require(URL(string: "https://127.0.0.1:\(port)/"))

    let clock = ContinuousClock()
    let probeStart = clock.now
    let task = Task {
      try await ConcreteCertificateProbe().untrustedCertificateSHA256(for: url)
    }
    defer { task.cancel() }

    try await pollUntil(timeout: .seconds(2), description: "Probe never sent a TLS ClientHello") {
      clientHelloReceived.withLock { $0 }
    }

    let cancelInstant = clock.now
    task.cancel()
    await #expect(throws: CancellationError.self) {
      try await task.value
    }
    let elapsed = clock.now - cancelInstant
    #expect(elapsed < .seconds(2), "Cancellation took \(elapsed); the probe timeout is 5 s")
    let totalElapsed = clock.now - probeStart
    #expect(
      totalElapsed < .seconds(4),
      "Probe ended after \(totalElapsed); the 5 s probe timeout must not be what ended it"
    )
  }

  @Test("The delegate cancels a system-trusted challenge after recording the outcome")
  func delegateCancelsSystemTrustedChallenge() throws {
    let trust = try makeSelfSignedTrust(anchoredByService: true)

    try expectDelegateCancels(trust: trust, systemTrusted: true)
  }

  @Test("The delegate cancels an untrusted challenge after recording the outcome")
  func delegateCancelsUntrustedChallenge() throws {
    let trust = try makeSelfSignedTrust(anchoredByService: false)

    try expectDelegateCancels(trust: trust, systemTrusted: false)
  }

  @Test(
    "The delegate cancels fallback challenges and records no outcome",
    arguments: FallbackChallenge.allCases
  )
  func delegateCancelsFallbackChallenge(_ scenario: FallbackChallenge) throws {
    let recordedOutcome = OSAllocatedUnfairLock<CertificateProbeOutcome?>(initialState: nil)
    let delegate = CertificateProbeDelegate(
      host: ProbeTestCertificate.host,
      outcome: recordedOutcome
    )
    let challenge = try scenario.makeChallenge()

    var disposition: URLSession.AuthChallengeDisposition?
    var credential: URLCredential?
    delegate.urlSession(URLSession.shared, didReceive: challenge) { receivedDisposition, receivedCredential in
      disposition = receivedDisposition
      credential = receivedCredential
    }

    #expect(disposition == .cancelAuthenticationChallenge)
    #expect(credential == nil)
    #expect(recordedOutcome.withLock { $0 } == nil)
  }
}

/// Challenges the delegate must refuse without recording an outcome: the
/// fallback path cancels too, so the probe never sends an HTTP request.
enum FallbackChallenge: CaseIterable, Sendable, CustomStringConvertible {
  /// A server-trust challenge for a host other than the delegate's `host`.
  case differentHost
  /// An authentication method other than server trust.
  case httpBasicAuthentication

  var description: String {
    switch self {
    case .differentHost: "server trust for another host"
    case .httpBasicAuthentication: "HTTP basic authentication"
    }
  }

  func makeChallenge() throws -> URLAuthenticationChallenge {
    let protectionSpace: URLProtectionSpace
    switch self {
    case .differentHost:
      protectionSpace = ServerTrustProtectionSpace(
        host: "other.test",
        port: 443,
        trust: try makeSelfSignedTrust(anchoredByService: true)
      )
    case .httpBasicAuthentication:
      protectionSpace = URLProtectionSpace(
        host: ProbeTestCertificate.host,
        port: 443,
        protocol: "https",
        realm: nil,
        authenticationMethod: NSURLAuthenticationMethodHTTPBasic
      )
    }
    return URLAuthenticationChallenge(
      protectionSpace: protectionSpace,
      proposedCredential: nil,
      previousFailureCount: 0,
      failureResponse: nil,
      error: nil,
      sender: StubChallengeSender()
    )
  }
}

/// Self-signed certificate for `pihole.test`, generated with:
///
///     openssl req -x509 -newkey rsa:2048 -nodes -keyout key.pem -out cert.pem \
///       -days 365 -subj "/CN=pihole.test" \
///       -addext "subjectAltName=DNS:pihole.test" \
///       -addext "basicConstraints=critical,CA:TRUE" \
///       -addext "keyUsage=critical,digitalSignature,keyEncipherment,keyCertSign" \
///       -addext "extendedKeyUsage=serverAuth" -sha256
///     openssl x509 -in cert.pem -outform DER | base64
///
/// Validity is one year, not ten: macOS rejects a TLS certificate whose validity
/// period exceeds 825 days (`errSecCertificateValidityPeriodTooLong`, -67901),
/// so a ten-year certificate can never pass `SecTrustEvaluateWithError`.
private enum ProbeTestCertificate {
  static let host = "pihole.test"
  /// 2027-01-15T08:00:00Z, inside the certificate's validity window.
  static let verifyDate = Date(timeIntervalSince1970: 1_800_000_000)
  /// SHA-256 of the DER data, in `ServerTrustEvaluator.leafSHA256(of:)` format
  /// (lowercase hex, no separators). Computed independently with:
  ///
  ///     echo "<base64DER>" | base64 -d | shasum -a 256
  static let sha256 = "7f60a2e91673e19255ce2e4fae1063fdec1b05f12078930ec4574b439f58b47f"
  static let base64DER = """
    MIIDKTCCAhGgAwIBAgIUF07G8UFL1p4dbRGoXXRd5Y9JPV4wDQYJKoZIhvcNAQELBQAwFjEUMBIG
    A1UEAwwLcGlob2xlLnRlc3QwHhcNMjYxMjA4MDAzMjQ5WhcNMjcxMjA4MDAzMjQ5WjAWMRQwEgYD
    VQQDDAtwaWhvbGUudGVzdDCCASIwDQYJKoZIhvcNAQEBBQADggEPADCCAQoCggEBALOLXGJ5ufWh
    l3tdK9YSEd6PbfTIl9H4CyiJmRdjFuOfzXEu+T/WyYDcdHWi3YetpwEYGT80g6PYIyqFmyuCS22D
    SeZfRqNlfAYWtQHDIH+XSu9y6pwwxMqf4N2NYOptK2A8ezzrf9rDNopY3xNcVRKTFWumRDilPyKs
    bXK9z8i9XhdLmrEy9UdFNsua4hcmJD5enjPJQEbZfNQ0MIXd5Mqz/aoTmc/KJJXoP1VWeiPVJPp4
    1HeiL3JytQR9jS1kldld/f+TQI4OLKWbbR2zyGZPTiHawHnyeQXCmndVOVaQ+8myPpU4BWj8l0Y+
    EvRrD74c/bY/bvUTkUSQEV0JVVUCAwEAAaNvMG0wHQYDVR0OBBYEFKUGDMuW3iA64nw9UpEI00AA
    fm72MBYGA1UdEQQPMA2CC3BpaG9sZS50ZXN0MA8GA1UdEwEB/wQFMAMBAf8wDgYDVR0PAQH/BAQD
    AgKkMBMGA1UdJQQMMAoGCCsGAQUFBwMBMA0GCSqGSIb3DQEBCwUAA4IBAQAijdsJ74+NtNNyoJdR
    UVFl5tweL+3qQOC4kYd5N0h8aKQIoia4BK8bJobgtnWu/alARiY6ZbAK1+J30oKmTfkVoXtKknYu
    dYHKPcMU/6x8343j1VwGi9f6jQs9HSySeIqHnBFbVHSqfKlvVw5kCpHWkZm+35+M53PAhf0+GmLZ
    m8XiCZ05/7hjHHItRPQC8obeYhF5DQgjtWxxp+MroCHdYgkeQH2Gtdg1oTnNFyUdPZ3/ROzdIa1v
    6QJp5uBdsziT722x2qKgz9f3m9RZ3an/LdOuaOgFd7QsFBRuxzLdUI7/8juhNqaF3h/ouBKDOn1O
    vNtzwMTva5F6pEdRAkYi
    """
}

private struct WaitTimeout: Error, CustomStringConvertible {
  let description: String
}

/// Polls a thread-safe condition until it holds or the deadline passes.
/// The shared `waitUntil` helper is main-actor turn-based, so it cannot observe
/// events delivered on a listener queue.
private func pollUntil(
  timeout: Duration,
  description: String,
  pollInterval: Duration = .milliseconds(10),
  _ condition: @Sendable () -> Bool
) async throws {
  let clock = ContinuousClock()
  let deadline = clock.now + timeout
  while clock.now < deadline {
    if condition() { return }
    try await Task.sleep(for: pollInterval)
  }
  if condition() { return }
  throw WaitTimeout(description: description)
}

private func makeSelfSignedTrust(anchoredByService: Bool) throws -> SecTrust {
  let data = try #require(
    Data(base64Encoded: ProbeTestCertificate.base64DER, options: .ignoreUnknownCharacters)
  )
  let certificate = try #require(SecCertificateCreateWithData(nil, data as CFData))
  let policy = SecPolicyCreateSSL(true, ProbeTestCertificate.host as CFString)
  var trust: SecTrust?
  let createStatus = SecTrustCreateWithCertificates(certificate, policy, &trust)
  #expect(createStatus == errSecSuccess)
  let secTrust = try #require(trust)
  #expect(SecTrustSetVerifyDate(secTrust, ProbeTestCertificate.verifyDate as CFDate) == errSecSuccess)
  if anchoredByService {
    #expect(SecTrustSetAnchorCertificates(secTrust, [certificate] as CFArray) == errSecSuccess)
    #expect(SecTrustSetAnchorCertificatesOnly(secTrust, true) == errSecSuccess)
  }
  return secTrust
}

private func expectDelegateCancels(trust: SecTrust, systemTrusted: Bool) throws {
  try #require(
    ServerTrustEvaluator.leafSHA256(of: trust) == ProbeTestCertificate.sha256,
    "The evaluator and ProbeTestCertificate.sha256 must agree on the fixture fingerprint"
  )

  var evaluationError: CFError?
  let evaluated = SecTrustEvaluateWithError(trust, &evaluationError)
  try #require(
    evaluated == systemTrusted,
    "Precondition: SecTrustEvaluateWithError returned \(evaluated): \(String(describing: evaluationError))"
  )

  let recordedOutcome = OSAllocatedUnfairLock<CertificateProbeOutcome?>(initialState: nil)
  let delegate = CertificateProbeDelegate(
    host: ProbeTestCertificate.host,
    outcome: recordedOutcome
  )
  let challenge = URLAuthenticationChallenge(
    protectionSpace: ServerTrustProtectionSpace(
      host: ProbeTestCertificate.host,
      port: 443,
      trust: trust
    ),
    proposedCredential: nil,
    previousFailureCount: 0,
    failureResponse: nil,
    error: nil,
    sender: StubChallengeSender()
  )

  var disposition: URLSession.AuthChallengeDisposition?
  var credential: URLCredential?
  var outcomeInCompletionHandler: CertificateProbeOutcome?
  delegate.urlSession(URLSession.shared, didReceive: challenge) { receivedDisposition, receivedCredential in
    disposition = receivedDisposition
    credential = receivedCredential
    // Reading here proves the delegate recorded the outcome before answering.
    outcomeInCompletionHandler = recordedOutcome.withLock { $0 }
  }

  #expect(disposition == .cancelAuthenticationChallenge)
  #expect(credential == nil)

  let outcomeBeforeAnswer = try #require(outcomeInCompletionHandler)
  #expect(outcomeBeforeAnswer.systemTrusted == systemTrusted)
  #expect(outcomeBeforeAnswer.leafSHA256 == ProbeTestCertificate.sha256)

  let storedOutcome = try #require(recordedOutcome.withLock { $0 })
  #expect(storedOutcome.systemTrusted == systemTrusted)
  #expect(storedOutcome.leafSHA256 == ProbeTestCertificate.sha256)
}

private final class ServerTrustProtectionSpace: URLProtectionSpace, @unchecked Sendable {
  private let trust: SecTrust

  init(host: String, port: Int, trust: SecTrust) {
    self.trust = trust
    super.init(
      host: host,
      port: port,
      protocol: "https",
      realm: nil,
      authenticationMethod: NSURLAuthenticationMethodServerTrust
    )
  }

  required init?(coder: NSCoder) {
    nil
  }

  override var serverTrust: SecTrust? { trust }
}

private final class StubChallengeSender: NSObject, URLAuthenticationChallengeSender {
  func use(_ credential: URLCredential, for challenge: URLAuthenticationChallenge) {}
  func continueWithoutCredential(for challenge: URLAuthenticationChallenge) {}
  func cancel(_ challenge: URLAuthenticationChallenge) {}
  func performDefaultHandling(for challenge: URLAuthenticationChallenge) {}
  func rejectProtectionSpaceAndContinue(with challenge: URLAuthenticationChallenge) {}
}

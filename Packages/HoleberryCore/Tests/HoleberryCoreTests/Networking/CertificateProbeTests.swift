import Foundation
import Testing

@testable import HoleberryCore

@Suite("CertificateProbe")
struct CertificateProbeTests {
  @Test("HTTP URLs return nil without probing")
  func httpReturnsNil() async throws {
    let url = try #require(URL(string: "http://127.0.0.1:1"))

    let fingerprint = try await ConcreteCertificateProbe().untrustedCertificateSHA256(for: url)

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
    #expect(throws: ServerError.tlsUntrusted) {
      try CertificateProbeResult.fingerprint(
        outcome: nil,
        transportError: URLError(.serverCertificateUntrusted)
      )
    }
  }

  @Test("The delegate responds to the redirect callback")
  func delegateRespondsToRedirectSelector() {
    let delegate = CertificateProbeDelegate(host: "pihole.local", state: CertificateProbeState())
    let selector = #selector(
      URLSessionTaskDelegate.urlSession(
        _:task:willPerformHTTPRedirection:newRequest:completionHandler:
      )
    )

    #expect((delegate as NSObject).responds(to: selector))
  }
}

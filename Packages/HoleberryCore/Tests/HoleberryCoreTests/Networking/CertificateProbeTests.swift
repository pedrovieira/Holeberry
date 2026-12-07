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
    #expect(throws: ServerError.tlsUntrusted) {
      try CertificateProbeResult.fingerprint(
        outcome: nil,
        transportError: URLError(.serverCertificateUntrusted)
      )
    }
  }
}

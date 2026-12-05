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
}

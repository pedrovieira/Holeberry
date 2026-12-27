import Foundation
import HoleberryCoreTestSupport
import Testing

@testable import HoleberryCore

@Suite("CertificateIssue")
struct CertificateIssueTests {
  private func httpsConfig(trust: ServerTrust?) -> ServerConfig {
    ServerConfig(label: "Test", url: "https://test.local", version: .v6, trust: trust)
  }

  private func state(_ host: String?) -> ServerConnectionState {
    .certificateRejected(lastSeen: nil, host: host)
  }

  @Test("No issue without a rejected certificate state")
  func noIssueWithoutRejection() {
    let config = httpsConfig(trust: .pinned(sha256: "abc"))
    #expect(CertificateIssue(config: config, state: nil) == nil)
    #expect(CertificateIssue(config: config, state: .healthy) == nil)
    #expect(CertificateIssue(config: config, state: .authError(reason: .authenticationFailed)) == nil)
    #expect(CertificateIssue(config: config, state: .unreachable(lastSeen: nil)) == nil)
  }

  @Test("An HTTP server reports an insecure redirect")
  func httpReportsInsecureRedirect() {
    let config = ServerConfig(label: "Test", url: "http://test.local", version: .v6)
    let issue = CertificateIssue(config: config, state: .certificateRejected(lastSeen: nil))
    #expect(issue == .insecureRedirect)
  }

  @Test("An HTTPS server with a saved pin reports a changed certificate")
  func pinnedReportsChanged() {
    let config = httpsConfig(trust: .pinned(sha256: "abc"))
    let issue = CertificateIssue(config: config, state: .certificateRejected(lastSeen: nil))
    #expect(issue == .certificateChanged)
  }

  @Test("An HTTPS server with system trust reports an untrusted certificate")
  func systemTrustReportsUntrusted() {
    let config = httpsConfig(trust: .system)
    let issue = CertificateIssue(config: config, state: .certificateRejected(lastSeen: nil))
    #expect(issue == .certificateUntrusted)
  }

  @Test("An HTTPS server without a decision reports an untrusted certificate")
  func missingTrustReportsUntrusted() {
    let config = httpsConfig(trust: nil)
    let issue = CertificateIssue(config: config, state: .certificateRejected(lastSeen: nil))
    #expect(issue == .certificateUntrusted)
  }

  @Test("A rejection from a different host reports an untrusted redirect")
  func differentHostReportsUntrustedRedirect() {
    let pinned = httpsConfig(trust: .pinned(sha256: "abc"))
    let system = httpsConfig(trust: .system)
    let unpinned = httpsConfig(trust: nil)
    let http = ServerConfig(label: "Test", url: "http://test.local", version: .v6)

    #expect(
      CertificateIssue(config: pinned, state: state("proxy.home"))
        == .untrustedRedirect(host: "proxy.home")
    )
    #expect(
      CertificateIssue(config: system, state: state("proxy.home"))
        == .untrustedRedirect(host: "proxy.home")
    )
    #expect(
      CertificateIssue(config: unpinned, state: state("proxy.home"))
        == .untrustedRedirect(host: "proxy.home")
    )
    #expect(
      CertificateIssue(config: http, state: state("proxy.home"))
        == .untrustedRedirect(host: "proxy.home")
    )
    #expect(CertificateIssue(config: pinned, state: state("TEST.local")) == .certificateChanged)
    #expect(CertificateIssue(config: http, state: state("test.local")) == .insecureRedirect)
  }
}

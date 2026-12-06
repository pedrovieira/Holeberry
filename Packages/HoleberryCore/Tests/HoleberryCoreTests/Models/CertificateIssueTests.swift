import Foundation
import Testing

@testable import HoleberryCore

@Suite("CertificateIssue")
struct CertificateIssueTests {
  private func httpsConfig(trust: ServerTrust?) -> ServerConfig {
    ServerConfig(label: "Test", url: "https://test.local", version: .v6, trust: trust)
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

  @Test("httpsURL upgrades only a valid HTTP URL and keeps host, port, and path")
  func httpsURLUpgradesHTTP() {
    #expect(ServerConfig.httpsURL(for: "http://test.local") == "https://test.local")
    #expect(ServerConfig.httpsURL(for: "http://test.local:8080/admin") == "https://test.local:8080/admin")
  }

  @Test("httpsURL rejects HTTPS and invalid URLs")
  func httpsURLRejectsOtherInputs() {
    #expect(ServerConfig.httpsURL(for: "https://test.local") == nil)
    #expect(ServerConfig.httpsURL(for: "ftp://test.local") == nil)
    #expect(ServerConfig.httpsURL(for: "not a url") == nil)
  }
}

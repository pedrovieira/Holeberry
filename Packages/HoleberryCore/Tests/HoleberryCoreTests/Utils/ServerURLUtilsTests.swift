import Foundation
import Testing

@testable import HoleberryCore

@Suite("ServerURLUtils")
struct ServerURLUtilsTests {
  @Test(
    "An edit that normalizes to the stored URL keeps it verbatim",
    arguments: [
      ("https://pi.local", "https://pi.local"),
      ("https://pi.local/admin", "https://pi.local"),
      ("https://pi.local/", "https://pi.local"),
      ("https://pi.local/admin/?x=1#f", "https://pi.local"),
      ("https://pi.local:8443/pihole/", "https://pi.local:8443/pihole/"),
      ("  https://pi.local:8443/pihole/  ", "https://pi.local:8443/pihole/")
    ]
  )
  func editURLNormalizingToCurrentIsUnchanged(input: String, current: String) {
    #expect(ServerURLUtils.resolvedEditURL(input, current: current) == current)
    #expect(!ServerURLUtils.editChangesURL(input, current: current))
  }

  @Test func editURLDetectsHostAndSchemeChanges() {
    let current = "https://pi.local"

    #expect(ServerURLUtils.resolvedEditURL("https://other.local", current: current) == "https://other.local")
    #expect(ServerURLUtils.resolvedEditURL("http://pi.local", current: current) == "http://pi.local")
    #expect(ServerURLUtils.editChangesURL("https://other.local", current: current))
    #expect(ServerURLUtils.editChangesURL("http://pi.local", current: current))
  }

  @Test("httpsURL upgrades only a valid HTTP URL and keeps host, port, and path")
  func httpsURLUpgradesHTTP() {
    #expect(ServerURLUtils.httpsURL(for: "http://test.local") == "https://test.local")
    #expect(ServerURLUtils.httpsURL(for: "http://test.local:8080/admin") == "https://test.local:8080/admin")
  }

  @Test("httpsURL rejects HTTPS and invalid URLs")
  func httpsURLRejectsOtherInputs() {
    #expect(ServerURLUtils.httpsURL(for: "https://test.local") == nil)
    #expect(ServerURLUtils.httpsURL(for: "ftp://test.local") == nil)
    #expect(ServerURLUtils.httpsURL(for: "not a url") == nil)
  }

  @Test("differentHost returns a non-empty host only when it differs, ignoring case and port")
  func differentHostIgnoresCasePortAndIPv6Brackets() {
    #expect(ServerURLUtils.differentHost("proxy.home", from: "https://pi.hole") == "proxy.home")
    #expect(ServerURLUtils.differentHost("PI.hole", from: "https://pi.hole") == nil)
    #expect(ServerURLUtils.differentHost("pi.hole", from: "https://pi.hole:8443") == nil)
    #expect(ServerURLUtils.differentHost("fd00::1", from: "https://[fd00::1]") == nil)
    #expect(ServerURLUtils.differentHost(nil, from: "https://pi.hole") == nil)
    #expect(ServerURLUtils.differentHost("", from: "https://pi.hole") == nil)
    #expect(ServerURLUtils.differentHost("proxy.home", from: "not a url") == nil)
  }
}

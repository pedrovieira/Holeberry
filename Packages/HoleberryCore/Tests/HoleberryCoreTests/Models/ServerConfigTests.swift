import Defaults
import Foundation
import HoleberryCoreTestSupport
import Testing

@testable import HoleberryCore

@Suite("ServerConfig")
struct ServerConfigTests {
  @Test func defaults() {
    let server = ServerConfig(label: nil, url: "http://192.168.1.100:80", version: .v6)
    #expect(server.id.uuidString.isEmpty == false)
    #expect(server.label == nil)
    #expect(server.url == "http://192.168.1.100:80")
    #expect(server.version == .v6)
  }

  @Test func withLabel() {
    let server = ServerConfig(label: "Home", url: "https://pihole.local:443", version: .v6)
    #expect(server.label == "Home")
    #expect(server.url == "https://pihole.local:443")
  }

  @Test func versionAfterDetection() {
    var server = ServerConfig(label: nil, url: "http://192.168.1.100", version: .v5)
    server.version = .v6
    #expect(server.version == .v6)
  }

  @Test func equality() {
    let id = UUID()
    let server1 = ServerConfig(id: id, label: "A", url: "http://a.com", version: .v6)
    let server2 = ServerConfig(id: id, label: "B", url: "http://b.com", version: .v6)
    #expect(server1 == server2)  // equal by id
  }

  @Test func connectionComparisonIncludesIDURLAndVersion() {
    let id = UUID()
    let server = ServerConfig(id: id, url: "http://pihole.local", version: .v6)

    #expect(server.hasSameConnection(as: server))
    #expect(!server.hasSameConnection(as: ServerConfig(url: server.url, version: .v6)))
    #expect(!server.hasSameConnection(as: ServerConfig(id: id, url: "http://other.local", version: .v6)))
    #expect(!server.hasSameConnection(as: ServerConfig(id: id, url: server.url, version: .v5)))
  }

  @Test func connectionComparisonIgnoresLabelAndIcon() {
    let server = ServerConfig(label: "Home", icon: "house", url: "http://pihole.local", version: .v6)
    var renamed = server
    renamed.label = "Office"
    renamed.icon = "building"

    #expect(server.hasSameConnection(as: renamed))
  }

  @Test func codableRoundTrip() throws {
    let server = ServerConfig(label: "Test", url: "http://test.com:8080", version: .v6)
    let data = try TestJSON.encoder.encode(server)
    let decoded = try TestJSON.decoder.decode(ServerConfig.self, from: data)
    #expect(server.id == decoded.id)
    #expect(server.label == decoded.label)
    #expect(server.url == decoded.url)
    #expect(server.version == decoded.version)
  }

  @Test func codableNilLabel() throws {
    let server = ServerConfig(label: nil, url: "http://test.com", version: .v5)
    let data = try TestJSON.encoder.encode(server)
    let decoded = try TestJSON.decoder.decode(ServerConfig.self, from: data)
    #expect(decoded.label == nil)
    #expect(decoded.version == .v5)
  }

  @Test func connectionComparisonIncludesCredentialRevision() {
    let id = UUID()
    let revision = UUID()
    let unrevisioned = ServerConfig(id: id, url: "http://pihole.local", version: .v6)
    let revised = ServerConfig(
      id: id,
      url: "http://pihole.local",
      version: .v6,
      connectionRevision: revision
    )
    let otherRevision = ServerConfig(
      id: id,
      url: "http://pihole.local",
      version: .v6,
      connectionRevision: UUID()
    )

    #expect(!unrevisioned.hasSameConnection(as: revised))
    #expect(!revised.hasSameConnection(as: unrevisioned))
    #expect(!revised.hasSameConnection(as: otherRevision))
    #expect(revised.hasSameConnection(as: revised))
    #expect(unrevisioned == revised)  // equality stays by id
  }

  @Test func connectionRevisionDefaultsToNil() {
    #expect(ServerConfig(url: "http://pihole.local", version: .v6).connectionRevision == nil)
  }

  @Test func trustDefaultsToNil() {
    #expect(ServerConfig(url: "https://pihole.local", version: .v6).trust == nil)
  }

  @Test func connectionComparisonIncludesTrust() {
    let id = UUID()
    let unprobed = ServerConfig(id: id, url: "https://pihole.local", version: .v6)
    let systemTrusted = ServerConfig(
      id: id,
      url: "https://pihole.local",
      version: .v6,
      trust: .system
    )
    let pinned = ServerConfig(
      id: id,
      url: "https://pihole.local",
      version: .v6,
      trust: .pinned(sha256: "abc")
    )
    let otherPin = ServerConfig(
      id: id,
      url: "https://pihole.local",
      version: .v6,
      trust: .pinned(sha256: "def")
    )

    #expect(!unprobed.hasSameConnection(as: systemTrusted))
    #expect(!systemTrusted.hasSameConnection(as: unprobed))
    #expect(!systemTrusted.hasSameConnection(as: pinned))
    #expect(!pinned.hasSameConnection(as: otherPin))
    #expect(pinned.hasSameConnection(as: pinned))
  }

  @Test(
    "Validated URL accepts http and https servers",
    arguments: [
      "http://192.168.1.2",
      "https://pi.example:8443/admin",
      "HTTP://pi.local",
      "http://[fd00::1]"
    ]
  )
  func validatedURLAcceptsHTTPServers(url: String) {
    #expect(ServerConfig.validatedURL(url) != nil)
  }

  @Test(
    "Validated URL rejects non-HTTP or hostless input",
    arguments: ["ftp://host", "//host", "/pihole", "pihole.local", "192.168.1.2", ""]
  )
  func validatedURLRejectsInvalidServers(url: String) {
    #expect(ServerConfig.validatedURL(url) == nil)
  }

  @Test(
    "Normalized URL strips admin paths and preserves the host",
    arguments: [
      ("http://pi.local/admin", "http://pi.local"),
      ("http://pi.local/admin/", "http://pi.local"),
      ("https://pi.local:8443/admin/login", "https://pi.local:8443"),
      ("http://pi.local/", "http://pi.local"),
      ("http://pi.local", "http://pi.local"),
      ("  http://pi.local/admin  ", "http://pi.local"),
      ("http://admin", "http://admin"),
      ("http://admin/admin", "http://admin"),
      ("http://pi.local/pihole/admin", "http://pi.local/pihole"),
      ("http://[fd00::1]/admin", "http://[fd00::1]"),
      ("http://192.168.1.2/admin", "http://192.168.1.2"),
      ("http://192.168.1.2/admin/", "http://192.168.1.2"),
      ("http://192.168.1.2:8080/admin/login", "http://192.168.1.2:8080"),
      ("https://10.0.0.5/", "https://10.0.0.5"),
      ("http://192.168.1.2", "http://192.168.1.2"),
      ("http://192.168.1.2/pihole/admin", "http://192.168.1.2/pihole"),
      ("https://pi.local/team%2Fhome/admin", "https://pi.local/team%2Fhome"),
      ("\nhttp://pi.local/admin\n", "http://pi.local"),
      ("http://pi.hole/admin/settings/dhcp", "http://pi.hole"),
      ("http://pi.hole/admin/settings/dhcp/", "http://pi.hole"),
      ("http://pi.hole/pihole/admin/settings/dhcp", "http://pi.hole/pihole"),
      ("http://pi.hole/admin/index.php?tab=sysadmin#top", "http://pi.hole"),
      ("https://pi.hole:8443/Admin/queries", "https://pi.hole:8443"),
      ("http://pi.hole/administrator", "http://pi.hole/administrator"),
      ("http://pi.hole/pihole/", "http://pi.hole/pihole"),
      ("http://pi.hole/?foo=bar", "http://pi.hole")
    ]
  )
  func normalizedURLStripsAdminPaths(input: String, expected: String) {
    #expect(ServerConfig.normalizedURL(input) == expected)
  }

  @Test func normalizedURLKeepsHostsNamedAdminValid() {
    #expect(ServerConfig.validatedURL(ServerConfig.normalizedURL("http://admin")) != nil)
  }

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
    #expect(ServerConfig.resolvedEditURL(input, current: current) == current)
    #expect(!ServerConfig.editChangesURL(input, current: current))
  }

  @Test func editURLDetectsHostAndSchemeChanges() {
    let current = "https://pi.local"

    #expect(ServerConfig.resolvedEditURL("https://other.local", current: current) == "https://other.local")
    #expect(ServerConfig.resolvedEditURL("http://pi.local", current: current) == "http://pi.local")
    #expect(ServerConfig.editChangesURL("https://other.local", current: current))
    #expect(ServerConfig.editChangesURL("http://pi.local", current: current))
  }

  @Test func legacyJSONWithoutConnectionRevisionDecodes() throws {
    let id = UUID()
    let json = """
      {"id":"\(id.uuidString)","label":"Home","url":"http://pihole.local","version":"v6"}
      """
    let decoded = try TestJSON.decoder.decode(ServerConfig.self, from: Data(json.utf8))

    #expect(decoded.id == id)
    #expect(decoded.label == "Home")
    #expect(decoded.connectionRevision == nil)
    #expect(
      decoded.hasSameConnection(as: ServerConfig(id: id, url: "http://pihole.local", version: .v6)))
  }

  @Test func codablePreservesConnectionRevision() throws {
    let revision = UUID()
    let server = ServerConfig(
      label: "Home",
      url: "http://pihole.local",
      version: .v6,
      connectionRevision: revision
    )
    let data = try TestJSON.encoder.encode(server)
    let decoded = try TestJSON.decoder.decode(ServerConfig.self, from: data)

    #expect(decoded.connectionRevision == revision)
    #expect(server.hasSameConnection(as: decoded))
  }

  @Test func legacyJSONWithoutTrustDecodes() throws {
    let id = UUID()
    let json = """
      {"id":"\(id.uuidString)","label":"Home","url":"https://pihole.local","version":"v6"}
      """
    let decoded = try TestJSON.decoder.decode(ServerConfig.self, from: Data(json.utf8))

    #expect(decoded.id == id)
    #expect(decoded.trust == nil)
    #expect(
      decoded.hasSameConnection(
        as: ServerConfig(id: id, url: "https://pihole.local", version: .v6)))
  }

  @Test func codablePreservesTrust() throws {
    let server = ServerConfig(
      label: "Home",
      url: "https://pihole.local",
      version: .v6,
      trust: .pinned(sha256: "abc123")
    )
    let data = try TestJSON.encoder.encode(server)
    let decoded = try TestJSON.decoder.decode(ServerConfig.self, from: data)

    #expect(decoded.trust == .pinned(sha256: "abc123"))
    #expect(server.hasSameConnection(as: decoded))
  }
}

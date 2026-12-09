import Testing

@testable import HoleberryCore

@Suite("String extensions")
@MainActor
struct StringExtensionsTests {
  @Test(
    "Extracts the hostname without credentials, port, path, query, or fragment",
    arguments: [
      ("http://pihole.local", "pihole.local"),
      ("https://pihole.example:8443/admin?view=stats#queries", "pihole.example"),
      ("https://user:password@pihole.example/admin", "pihole.example"),
      ("http://192.168.1.20:8080/admin", "192.168.1.20"),
      ("http://[2001:db8::1]:8080/admin", "[2001:db8::1]"),
      ("https://PiHole.Example/admin", "PiHole.Example"),
      ("ftp://pihole.example/file", "pihole.example")
    ]
  )
  func extractsHostname(input: String, expected: String) {
    #expect(input.hostname == expected)
  }

  @Test(
    "Returns nil for empty, malformed, relative, or hostless URLs",
    arguments: [
      "", " ", "not a url", "pihole.local/admin", "/admin",
      "http://", "http:///admin", "http://[invalid", "file:///tmp/test", "about:blank"
    ]
  )
  func missingHostname(input: String) {
    #expect(input.hostname == nil)
  }

  @Test(
    "Removes one case-insensitive leading www. label",
    arguments: [
      ("www.example.com", "example.com"),
      ("WWW.Example.com", "Example.com"),
      ("www.www.example.com", "www.example.com"),
      ("example.com", "example.com"),
      ("www.", "www."),
      ("wwwexample.com", "wwwexample.com"),
      ("sub.www.example.com", "sub.www.example.com")
    ]
  )
  func stripsOneWWWLabel(input: String, expected: String) {
    #expect(input.withoutWWW == expected)
  }

  @Test(
    "Recognizes IPv4 and IPv6 address literals",
    arguments: ["192.168.1.10", "::1", "fe80::1"]
  )
  func recognizesIPAddress(input: String) {
    #expect(input.isIPAddress)
  }

  @Test(
    "Rejects hostnames, empty strings, and incomplete or out-of-range IPv4 addresses",
    arguments: ["example.com", "", "192.168.1", "999.1.1.1"]
  )
  func rejectsNonIPAddress(input: String) {
    #expect(!input.isIPAddress)
  }
}

import Testing

@testable import HoleberryCore

@MainActor
@Suite("PiholeURLNormalizer")
struct PiholeURLNormalizerTests {
  @Test(
    "Cuts at the first admin segment and keeps the prefix",
    arguments: [
      ("http://pi.hole/admin/settings/dhcp", "http://pi.hole"),
      ("http://pi.hole/pihole/admin/settings/dhcp", "http://pi.hole/pihole"),
      ("http://pi.hole/a/admin/b/admin/c", "http://pi.hole/a"),
      ("http://pi.hole:8080/pihole/admin/login", "http://pi.hole:8080/pihole"),
      ("http://[fd00::1]:8080/pihole/admin/queries", "http://[fd00::1]:8080/pihole")
    ]
  )
  func cutsAtFirstAdminSegment(input: String, expected: String) {
    #expect(PiholeURLNormalizer.normalizedURL(input) == expected)
  }

  @Test(
    "Normalizes IPv4 addresses over http and https",
    arguments: [
      ("http://192.168.1.2", "http://192.168.1.2"),
      ("https://192.168.1.2", "https://192.168.1.2"),
      ("http://192.168.1.2/", "http://192.168.1.2"),
      ("https://192.168.1.2/", "https://192.168.1.2"),
      ("http://192.168.1.2/admin", "http://192.168.1.2"),
      ("https://192.168.1.2/admin/", "https://192.168.1.2"),
      ("http://192.168.1.2/admin/settings/dhcp", "http://192.168.1.2"),
      ("https://192.168.1.2/admin/queries?type=blocked#top", "https://192.168.1.2"),
      ("http://192.168.1.2:8080/admin/login", "http://192.168.1.2:8080"),
      ("https://10.0.0.5:8443/admin/index.php", "https://10.0.0.5:8443"),
      ("http://192.168.1.2/pihole/admin/settings", "http://192.168.1.2/pihole"),
      ("https://10.0.0.5/pihole/admin", "https://10.0.0.5/pihole")
    ]
  )
  func normalizesIPv4Addresses(input: String, expected: String) {
    #expect(PiholeURLNormalizer.normalizedURL(input) == expected)
  }

  @Test(
    "Matches admin case-insensitively as an exact segment",
    arguments: [
      ("http://pi.hole/ADMIN", "http://pi.hole"),
      ("https://pi.hole/Admin/queries", "https://pi.hole"),
      ("http://pi.hole/administrator", "http://pi.hole/administrator"),
      ("http://pi.hole/adminx/admin", "http://pi.hole/adminx"),
      ("http://pi.hole/admin.php", "http://pi.hole/admin.php"),
      ("http://pi.hole/my-admin", "http://pi.hole/my-admin")
    ]
  )
  func matchesAdminAsExactSegmentIgnoringCase(input: String, expected: String) {
    #expect(PiholeURLNormalizer.normalizedURL(input) == expected)
  }

  @Test(
    "Removes trailing slashes, query, and fragment",
    arguments: [
      ("http://pi.hole/pihole///", "http://pi.hole/pihole"),
      ("http://pi.hole//admin", "http://pi.hole"),
      ("http://pi.hole/?foo=bar", "http://pi.hole"),
      ("http://pi.hole/#/dashboard", "http://pi.hole"),
      ("http://pi.hole:8080/pihole/admin/login?x=1#top", "http://pi.hole:8080/pihole")
    ]
  )
  func removesTrailingSlashesQueryAndFragment(input: String, expected: String) {
    #expect(PiholeURLNormalizer.normalizedURL(input) == expected)
  }

  @Test(
    "Never changes scheme, host, port, or user info",
    arguments: [
      ("http://admin", "http://admin"),
      ("http://admin/admin", "http://admin"),
      ("https://admin.local:8443/admin", "https://admin.local:8443"),
      ("http://user@pi.hole/admin", "http://user@pi.hole")
    ]
  )
  func preservesSchemeHostPortAndUserInfo(input: String, expected: String) {
    #expect(PiholeURLNormalizer.normalizedURL(input) == expected)
  }

  @Test(
    "Returns input trimmed and otherwise unchanged when there is no host",
    arguments: [
      ("", ""),
      ("   ", ""),
      ("  not a url  ", "not a url"),
      ("pi.hole/admin", "pi.hole/admin"),
      ("/admin/settings", "/admin/settings")
    ]
  )
  func returnsTrimmedInputWithoutHost(input: String, expected: String) {
    #expect(PiholeURLNormalizer.normalizedURL(input) == expected)
  }

  @Test(
    "Preserves percent-encoding in the kept prefix",
    arguments: [
      ("https://pi.local/team%2Fhome/admin", "https://pi.local/team%2Fhome"),
      ("http://pi.local/my%20pihole/admin/settings", "http://pi.local/my%20pihole")
    ]
  )
  func preservesPercentEncoding(input: String, expected: String) {
    #expect(PiholeURLNormalizer.normalizedURL(input) == expected)
  }

  @Test(
    "Is idempotent",
    arguments: [
      "http://pi.hole/admin/settings/dhcp",
      "http://pi.hole/pihole/admin/",
      "https://pi.hole:8443/Admin/queries?x=1#y",
      "http://pi.hole/administrator",
      "  http://pi.hole/  ",
      "http://192.168.1.2/admin/settings",
      "https://10.0.0.5:8443/admin/",
      "not a url"
    ]
  )
  func isIdempotent(input: String) {
    let once = PiholeURLNormalizer.normalizedURL(input)
    #expect(PiholeURLNormalizer.normalizedURL(once) == once)
  }
}

import Darwin
import Foundation

extension String {
  /// The URL hostname when this string has a nonempty one.
  public var hostname: String? {
    guard let host = URLComponents(string: self)?.host, !host.isEmpty else { return nil }
    return host
  }

  /// This hostname with one leading `www.` label removed, matched case-insensitively.
  public var withoutWWW: String {
    guard count > 4, prefix(4).lowercased() == "www." else { return self }
    return String(dropFirst(4))
  }

  /// Whether this string is an IPv4 or IPv6 address literal.
  var isIPAddress: Bool {
    var ipv4 = in_addr()
    var ipv6 = in6_addr()
    return withCString { inet_pton(AF_INET, $0, &ipv4) == 1 || inet_pton(AF_INET6, $0, &ipv6) == 1 }
  }
}

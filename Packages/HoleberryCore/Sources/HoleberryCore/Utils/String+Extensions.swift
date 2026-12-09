import Darwin
import Foundation

extension String {
  /// The URL hostname when this string has a nonempty one.
  public var hostname: String? {
    guard let host = URLComponents(string: self)?.host, !host.isEmpty else { return nil }
    return host
  }

  /// The domain identity with one leading `www.` removed.
  public var withoutWWWPrefix: String {
    let identity = PiholeDomain.identity(self)
    return identity.hasPrefix("www.") ? String(identity.dropFirst(4)) : identity
  }

  /// Whether this string is an IPv4 or IPv6 address literal.
  var isIPAddress: Bool {
    var ipv4 = in_addr()
    var ipv6 = in6_addr()
    return withCString { inet_pton(AF_INET, $0, &ipv4) == 1 || inet_pton(AF_INET6, $0, &ipv6) == 1 }
  }
}

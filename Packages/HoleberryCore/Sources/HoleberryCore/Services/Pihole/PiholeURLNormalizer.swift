import Foundation

/// Rewrites pasted Pi-hole web-UI addresses as the server base URL.
public enum PiholeURLNormalizer {
  /// Returns the server base URL for a pasted Pi-hole address.
  ///
  /// Trims surrounding whitespace and newlines, then drops the first path
  /// segment equal to `admin` and everything after it. The segment comparison
  /// is case-insensitive: `Admin` matches, `administrator` does not. Trailing
  /// slashes, the query, and the fragment are removed. Scheme, host, and port
  /// never change, so a host named `admin` stays intact, and matching uses the
  /// percent-encoded path so existing encoding is preserved.
  ///
  /// Strings that do not parse into components with a nonempty host are
  /// returned trimmed and otherwise unchanged.
  public static func normalizedURL(_ string: String) -> String {
    let trimmed = string.trimmingCharacters(in: .whitespacesAndNewlines)
    guard var components = URLComponents(string: trimmed), let host = components.host, !host.isEmpty else {
      return trimmed
    }

    let segments = components.percentEncodedPath.split(separator: "/", omittingEmptySubsequences: false)
    let retained = segments.prefix { $0.caseInsensitiveCompare("admin") != .orderedSame }
    var path = retained.joined(separator: "/")
    while path.hasSuffix("/") {
      path.removeLast()
    }
    components.percentEncodedPath = path
    components.query = nil
    components.fragment = nil
    return components.string ?? trimmed
  }
}

import Foundation

/// A domain and how many times Pi-hole blocked it.
public struct BlockedDomainCount: Equatable, Sendable {
  public let domain: String
  public let count: Int

  public init(domain: String, count: Int) {
    self.domain = domain
    self.count = count
  }

  /// Drops counts below 1; highest count first, then domain name ascending.
  static func ranked(_ entries: [BlockedDomainCount]) -> [BlockedDomainCount] {
    entries
      .filter { $0.count >= 1 }
      .sorted(using: [
        KeyPathComparator(\.count, order: .reverse),
        KeyPathComparator(\.domain, comparator: String.StandardComparator.lexical)
      ])
  }
}

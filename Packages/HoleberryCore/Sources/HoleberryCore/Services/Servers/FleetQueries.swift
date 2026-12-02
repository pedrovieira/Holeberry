import Foundation

/// Pure helpers shared by fleet-wide queries.
enum FleetQueries {
  /// Merges recent-blocked entries by domain, keeping the newest timestamp,
  /// counting the occurrences, and sorting newest first.
  static func mergeRecentBlocked(_ entries: [BlockedDomain]) -> [BlockedDomain] {
    Dictionary(grouping: entries, by: \.domain)
      .mapValues { occurrences in
        let mostRecent = occurrences.max { $0.timestamp < $1.timestamp } ?? occurrences[0]
        return BlockedDomain(
          domain: mostRecent.domain,
          timestamp: mostRecent.timestamp,
          count: occurrences.count,
          fromClientIp: mostRecent.fromClientIp)
      }
      .values
      .sorted { $0.timestamp > $1.timestamp }
  }
}

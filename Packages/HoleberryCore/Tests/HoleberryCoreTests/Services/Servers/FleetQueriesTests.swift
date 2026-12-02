import Foundation
import Testing

@testable import HoleberryCore

@MainActor
@Suite("FleetQueries")
struct FleetQueriesTests {
  @Test("Merging keeps the newest entry per domain, counts occurrences, and sorts newest first")
  func mergeRecentBlockedRemovesDuplicatesKeepsNewestCountsAndSorts() {
    let t1 = Date(timeIntervalSince1970: 1_000)
    let t2 = Date(timeIntervalSince1970: 2_000)
    let t3 = Date(timeIntervalSince1970: 3_000)
    let entries = [
      BlockedDomain(domain: "a.example", timestamp: t1, fromClientIp: "10.0.0.1"),
      BlockedDomain(domain: "a.example", timestamp: t3, fromClientIp: "10.0.0.3"),
      BlockedDomain(domain: "b.example", timestamp: t2, fromClientIp: "10.0.0.2")
    ]

    let merged = FleetQueries.mergeRecentBlocked(entries)

    #expect(
      merged == [
        BlockedDomain(domain: "a.example", timestamp: t3, count: 2, fromClientIp: "10.0.0.3"),
        BlockedDomain(domain: "b.example", timestamp: t2, count: 1, fromClientIp: "10.0.0.2")
      ])
  }

  @Test("Merging an empty list returns an empty list")
  func mergeRecentBlockedEmpty() {
    #expect(FleetQueries.mergeRecentBlocked([]).isEmpty)
  }
}

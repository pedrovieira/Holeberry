import Foundation
import Testing

@testable import HoleberryCore

@Suite("BlockedDomain merging")
struct BlockedDomainMergeTests {
  @Test("Merging keeps the newest entry per domain, counts occurrences, and sorts newest first")
  func mergedRemovesDuplicatesKeepsNewestCountsAndSorts() {
    let t1 = Date(timeIntervalSince1970: 1_000)
    let t2 = Date(timeIntervalSince1970: 2_000)
    let t3 = Date(timeIntervalSince1970: 3_000)
    let entries = [
      BlockedDomain(domain: "a.example", timestamp: t1, fromClientIp: "10.0.0.1"),
      BlockedDomain(domain: "a.example", timestamp: t3, fromClientIp: "10.0.0.3"),
      BlockedDomain(domain: "b.example", timestamp: t2, fromClientIp: "10.0.0.2")
    ]

    let merged = BlockedDomain.merged(entries)

    #expect(
      merged == [
        BlockedDomain(domain: "a.example", timestamp: t3, count: 2, fromClientIp: "10.0.0.3"),
        BlockedDomain(domain: "b.example", timestamp: t2, count: 1, fromClientIp: "10.0.0.2")
      ])
  }

  @Test("Merging an empty list returns an empty list")
  func mergedEmpty() {
    #expect(BlockedDomain.merged([]).isEmpty)
  }
}

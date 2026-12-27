import Foundation
import HoleberryCoreTestSupport
import Testing

@testable import HoleberryCore

private func domainCounts(_ pairs: [(String, Int)]) -> [BlockedDomainCount] {
  pairs.map { BlockedDomainCount(domain: $0.0, count: $0.1) }
}

private func summary(_ totalBlocked: Int) -> QuerySummary {
  QuerySummary(totalQueries: totalBlocked, totalBlocked: totalBlocked)
}

@Suite("TopBlockedDomains")
struct TopBlockedDomainsTests {
  private let serverA = ServerConfig(label: "A", url: "https://a.example", version: .v6)
  private let serverB = ServerConfig(label: "B", url: "https://b.example", version: .v6)

  private func makeBatch(
    servers: [ServerConfig],
    results: [UUID: Result<QuerySummary, ServerError>],
    topBlockedDomains: [UUID: Result<[BlockedDomainCount], ServerError>] = [:]
  ) -> QueryStatisticsBatch {
    QueryStatisticsBatch(
      servers: servers,
      results: results,
      topBlockedDomains: topBlockedDomains,
      observedAt: Date(timeIntervalSince1970: 0)
    )
  }

  @Test func sumsSharedDomains() throws {
    let batch = makeBatch(
      servers: [serverA, serverB],
      results: [
        serverA.id: .success(summary(10)),
        serverB.id: .success(summary(8))
      ],
      topBlockedDomains: [
        serverA.id: .success(domainCounts([("a.example.com", 6), ("b.example.com", 4)])),
        serverB.id: .success(domainCounts([("b.example.com", 5), ("c.example.com", 3)]))
      ]
    )
    let combined = try #require(batch.combinedTopBlockedDomains)
    #expect(combined.totalBlocked == 18)
    #expect(
      combined.domains
        == domainCounts([
          ("b.example.com", 9),
          ("a.example.com", 6),
          ("c.example.com", 3)
        ]))
    #expect(combined.hiddenServerCount == 0)
    #expect(combined.state == .list)
  }

  @Test func duplicateDomainInOneReply() throws {
    let batch = makeBatch(
      servers: [serverA],
      results: [serverA.id: .success(summary(5))],
      topBlockedDomains: [
        serverA.id: .success(domainCounts([("a.example.com", 3), ("a.example.com", 2)]))
      ]
    )
    let combined = try #require(batch.combinedTopBlockedDomains)
    #expect(combined.domains == domainCounts([("a.example.com", 5)]))
  }

  @Test func failedSummaryIsExcluded() throws {
    let batch = makeBatch(
      servers: [serverA, serverB],
      results: [
        serverA.id: .success(summary(10)),
        serverB.id: .failure(.network("summary down"))
      ],
      topBlockedDomains: [
        serverA.id: .success(domainCounts([("a.example.com", 10)]))
      ]
    )
    let combined = try #require(batch.combinedTopBlockedDomains)
    #expect(combined.totalBlocked == 10)
    #expect(combined.domains == domainCounts([("a.example.com", 10)]))
    #expect(batch.topBlockedResults[serverB.id] == .failure(.network("summary down")))
  }

  @Test func failedListIsExcluded() throws {
    let batch = makeBatch(
      servers: [serverA, serverB],
      results: [
        serverA.id: .success(summary(10)),
        serverB.id: .success(summary(8))
      ],
      topBlockedDomains: [
        serverA.id: .success(domainCounts([("a.example.com", 10)])),
        serverB.id: .failure(.network("list down"))
      ]
    )
    let combined = try #require(batch.combinedTopBlockedDomains)
    #expect(combined.totalBlocked == 10)
    #expect(combined.domains == domainCounts([("a.example.com", 10)]))
    #expect(batch.topBlockedResults[serverB.id] == .failure(.network("list down")))
  }

  @Test func missingListIsFailure() {
    let batch = makeBatch(
      servers: [serverA],
      results: [serverA.id: .success(summary(10))]
    )
    #expect(batch.combinedTopBlockedDomains == nil)
    #expect(
      batch.topBlockedResults[serverA.id]
        == .failure(.unknown("Missing top blocked domains result"))
    )
  }

  @Test func hiddenServerIsExcluded() throws {
    let batch = makeBatch(
      servers: [serverA, serverB],
      results: [
        serverA.id: .success(summary(10)),
        serverB.id: .success(summary(8))
      ],
      topBlockedDomains: [
        serverA.id: .success(domainCounts([("a.example.com", 10)])),
        serverB.id: .success([])
      ]
    )
    let combined = try #require(batch.combinedTopBlockedDomains)
    #expect(combined.totalBlocked == 10)
    #expect(combined.domains == domainCounts([("a.example.com", 10)]))
    #expect(combined.hiddenServerCount == 1)
    #expect(combined.state == .list)
    #expect(batch.topBlockedResults[serverB.id] == .success(summary(8)))
  }

  @Test func allHidden() throws {
    let batch = makeBatch(
      servers: [serverA, serverB],
      results: [
        serverA.id: .success(summary(10)),
        serverB.id: .success(summary(8))
      ],
      topBlockedDomains: [
        serverA.id: .success([]),
        serverB.id: .success([])
      ]
    )
    let combined = try #require(batch.combinedTopBlockedDomains)
    #expect(combined.state == .hidden)
    #expect(combined.hiddenServerCount == 2)
    #expect(combined.totalBlocked == 0)
    #expect(combined.domains.isEmpty)
  }

  @Test func hiddenAndFailed() throws {
    let batch = makeBatch(
      servers: [serverA, serverB],
      results: [
        serverA.id: .success(summary(10)),
        serverB.id: .failure(.network("down"))
      ],
      topBlockedDomains: [
        serverA.id: .success([])
      ]
    )
    let combined = try #require(batch.combinedTopBlockedDomains)
    #expect(combined.state == .hidden)
    #expect(combined.hiddenServerCount == 1)
    #expect(combined.domains.isEmpty)
  }

  @Test func nothingBlocked() throws {
    let batch = makeBatch(
      servers: [serverA],
      results: [serverA.id: .success(summary(0))],
      topBlockedDomains: [serverA.id: .success([])]
    )
    let combined = try #require(batch.combinedTopBlockedDomains)
    #expect(combined.state == .nothingBlocked)
    #expect(combined.totalBlocked == 0)
    #expect(combined.hiddenServerCount == 0)
    #expect(combined.domains.isEmpty)
  }

  @Test func nothingBlockedWithHidden() throws {
    let batch = makeBatch(
      servers: [serverA, serverB],
      results: [
        serverA.id: .success(summary(0)),
        serverB.id: .success(summary(8))
      ],
      topBlockedDomains: [
        serverA.id: .success([]),
        serverB.id: .success([])
      ]
    )
    let combined = try #require(batch.combinedTopBlockedDomains)
    #expect(combined.state == .nothingBlocked)
    #expect(combined.totalBlocked == 0)
    #expect(combined.hiddenServerCount == 1)
  }

  @Test func listNewerThanTotal() throws {
    let batch = makeBatch(
      servers: [serverA],
      results: [serverA.id: .success(summary(9))],
      topBlockedDomains: [
        serverA.id: .success(domainCounts([("a.example.com", 6), ("b.example.com", 4)]))
      ]
    )
    let combined = try #require(batch.combinedTopBlockedDomains)
    #expect(combined.totalBlocked == 10)
  }

  @Test func keepsTen() throws {
    let entries = (1...12).map { BlockedDomainCount(domain: "d\($0).example.com", count: $0) }
    let batch = makeBatch(
      servers: [serverA],
      results: [serverA.id: .success(summary(78))],
      topBlockedDomains: [serverA.id: .success(entries)]
    )
    let combined = try #require(batch.combinedTopBlockedDomains)
    #expect(combined.domains.count == 10)
    #expect(combined.domains.map(\.count) == Array((3...12).reversed()))
    #expect(combined.otherBlocked == 3)
  }

  @Test func overflow() {
    let batch = makeBatch(
      servers: [serverA, serverB],
      results: [
        serverA.id: .success(summary(Int.max)),
        serverB.id: .success(summary(1))
      ],
      topBlockedDomains: [
        serverA.id: .success(domainCounts([("a.example.com", 1)])),
        serverB.id: .success(domainCounts([("b.example.com", 1)]))
      ]
    )
    #expect(batch.combinedTopBlockedDomains == nil)
  }

  @Test func rankedSortsByCountThenLexicalDomain() {
    let entries = domainCounts([
      ("a10.example", 5),
      ("a2.example", 5),
      ("B.example", 5),
      ("z.example", 9),
      ("zero.example", 0),
      ("negative.example", -1)
    ])
    #expect(
      BlockedDomainCount.ranked(entries)
        == domainCounts([
          ("z.example", 9),
          ("B.example", 5),
          ("a10.example", 5),
          ("a2.example", 5)
        ]))
  }

  @Test(arguments: [
    (31_200, 19_225, 62),
    (10_000, 9_999, 99),
    (1_000, 1, 1),
    (5, 5, 100)
  ])
  func sharePercent(total: Int, top: Int, expected: Int) {
    let domains = TopBlockedDomains(
      state: .list,
      totalBlocked: total,
      domains: [BlockedDomainCount(domain: "a.example.com", count: top)]
    )
    #expect(domains.topSharePercent == expected)
  }
}

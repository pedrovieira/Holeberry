import Foundation
import HoleberryCoreTestSupport
import Testing

@testable import HoleberryCore

private final class ReadOnlyClientTestError: Error {}

@MainActor
@Suite("DNSReadOnlyClient")
struct DNSReadOnlyClientTests {
  @Test func readOnlyClientIsNotAControlClient() {
    let client: any DNSReadClient = DNSReadOnlyClient(MockPiholeAPI())

    #expect((client as? any DNSControlClient) == nil)
  }

  @Test func readOnlyClientForwardsReads() async throws {
    let blockedAt = Date(timeIntervalSince1970: 1_700_000_000)
    let blocked = BlockedDomain(
      domain: "ads.example",
      timestamp: blockedAt,
      count: 4,
      fromClientIp: "192.168.1.50"
    )
    let mock = MockPiholeAPI(url: "https://ro.local", version: .v5)
    mock.isPasswordless = true
    mock.checkStatusStub = .success(.disabled(.remaining(30)))
    mock.getQuerySummaryStub = .success(QuerySummary(totalQueries: 12, totalBlocked: 5))
    let slots = [QueryCountSlot(timestamp: blockedAt, duration: 600, totalQueries: 9, totalBlocked: 2)]
    mock.getQueryCountHistoryStub = .success(slots)
    mock.getRecentBlockedStub = .success([blocked])
    let client = DNSReadOnlyClient(mock)

    let interval = DateInterval(start: blockedAt, duration: 60)

    let passwordless = try await client.verifyCredential()
    #expect(passwordless == mock.isPasswordless)
    #expect(try await client.checkStatus() == .disabled(.remaining(30)))
    #expect(try await client.getQuerySummary() == QuerySummary(totalQueries: 12, totalBlocked: 5))
    #expect(try await client.getQueryCountHistory() == slots)
    #expect(
      try await client.getRecentBlocked(forClientIp: "192.168.1.50", interval: interval)
        == [blocked]
    )
    await client.close()

    let forwarded = try #require(mock.getRecentBlockedLastArgs)
    #expect(forwarded.forClientIp == "192.168.1.50")
    #expect(forwarded.interval == interval)

    #expect(mock.verifyCredentialCallCount == 1)
    #expect(mock.checkStatusCallCount == 1)
    #expect(mock.getQuerySummaryCallCount == 1)
    #expect(mock.getQueryCountHistoryCallCount == 1)
    #expect(mock.getRecentBlockedCallCount == 1)
    #expect(mock.closeCallCount == 1)

    #expect(mock.setBlockingCallCount == 0)
    #expect(mock.refreshBlocklistsCallCount == 0)
    #expect(mock.addDomainCallCount == 0)
    #expect(mock.deleteDomainCallCount == 0)
    #expect(mock.getDomainCallCount == 0)
    #expect(mock.getDomainsCallCount == 0)
  }

  @Test("getDeviceQueryCounts forwards the limit and the result")
  func getDeviceQueryCountsForwardsLimitAndResult() async throws {
    let expected = [
      DeviceQueryCount(name: "LGwebOSTV.lan", ipAddress: "192.168.1.40", totalQueries: 100, totalBlocked: 40),
      DeviceQueryCount(name: nil, ipAddress: "192.168.1.9", totalQueries: 7, totalBlocked: 0)
    ]
    let mock = MockPiholeAPI()
    mock.getDeviceQueryCountsStub = .success(expected)
    let client = DNSReadOnlyClient(mock)

    let devices = try await client.getDeviceQueryCounts(limit: 1000)

    #expect(devices == expected)
    #expect(mock.getDeviceQueryCountsCallCount == 1)
    #expect(mock.getDeviceQueryCountsLastLimit == 1000)
  }

  @Test func readOnlyClientPropagatesReadErrors() async {
    let mock = MockPiholeAPI()
    let client = DNSReadOnlyClient(mock)
    let error = ReadOnlyClientTestError()
    let interval = DateInterval(start: Date(timeIntervalSince1970: 1_700_000_000), duration: 60)

    mock.verifyCredentialStub = .failure(error)
    let verifyError = await #expect(throws: ReadOnlyClientTestError.self) {
      try await client.verifyCredential()
    }
    #expect(verifyError === error)

    mock.checkStatusStub = .failure(error)
    let statusError = await #expect(throws: ReadOnlyClientTestError.self) {
      _ = try await client.checkStatus()
    }
    #expect(statusError === error)

    mock.getQuerySummaryStub = .failure(error)
    let summaryError = await #expect(throws: ReadOnlyClientTestError.self) {
      _ = try await client.getQuerySummary()
    }
    #expect(summaryError === error)

    mock.getQueryCountHistoryStub = .failure(error)
    let historyError = await #expect(throws: ReadOnlyClientTestError.self) {
      _ = try await client.getQueryCountHistory()
    }
    #expect(historyError === error)

    mock.getRecentBlockedStub = .failure(error)
    let blockedError = await #expect(throws: ReadOnlyClientTestError.self) {
      _ = try await client.getRecentBlocked(forClientIp: "192.168.1.50", interval: interval)
    }
    #expect(blockedError === error)

    #expect(mock.verifyCredentialCallCount == 1)
    #expect(mock.checkStatusCallCount == 1)
    #expect(mock.getQuerySummaryCallCount == 1)
    #expect(mock.getQueryCountHistoryCallCount == 1)
    #expect(mock.getRecentBlockedCallCount == 1)
  }
}

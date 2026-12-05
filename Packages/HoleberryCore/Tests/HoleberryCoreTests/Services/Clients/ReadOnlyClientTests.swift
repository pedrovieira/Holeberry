import Foundation
import HoleberryCoreTestSupport
import Testing

@testable import HoleberryCore

@MainActor
@Suite("ReadOnlyClient")
struct ReadOnlyClientTests {
  @Test func readOnlyClientIsNotAControlClient() {
    let client: any DNSReadClient = ReadOnlyClient(MockPiholeAPI())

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
    let mock = MockPiholeAPI(label: "Read only", url: "https://ro.local", version: .v5)
    mock.isPasswordless = true
    mock.checkStatusStub = .success(.disabled(remainingSeconds: 30))
    mock.getQuerySummaryStub = .success(QuerySummary(totalQueries: 12, totalBlocked: 5))
    mock.getRecentBlockedStub = .success([blocked])
    let client = ReadOnlyClient(mock)

    #expect(client.id == mock.id)
    #expect(client.version == mock.version)
    #expect(await client.isPasswordless == mock.isPasswordless)

    let interval = DateInterval(start: blockedAt, duration: 60)

    try await client.verifyCredential()
    #expect(try await client.checkStatus() == .disabled(remainingSeconds: 30))
    #expect(try await client.getQuerySummary() == QuerySummary(totalQueries: 12, totalBlocked: 5))
    #expect(
      try await client.getRecentBlocked(forClientIp: "192.168.1.50", interval: interval)
        == [blocked]
    )
    await client.close()

    #expect(mock.verifyCredentialCallCount == 1)
    #expect(mock.checkStatusCallCount == 1)
    #expect(mock.getQuerySummaryCallCount == 1)
    #expect(mock.getRecentBlockedCallCount == 1)
    #expect(mock.closeCallCount == 1)

    #expect(mock.setBlockingCallCount == 0)
    #expect(mock.refreshBlocklistsCallCount == 0)
    #expect(mock.addDomainCallCount == 0)
    #expect(mock.deleteDomainCallCount == 0)
    #expect(mock.getDomainCallCount == 0)
    #expect(mock.getDomainsCallCount == 0)
  }
}

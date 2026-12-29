import Foundation

/// Read-only view of a control client. It does not conform to `DNSControlClient`,
/// so an `as?` cast cannot turn it back into a writer.
/// `OnDemandQueryStatisticsClient` wraps every client it builds in one.
@MainActor
final class DNSReadOnlyClient: DNSReadClient {
  private let client: any DNSControlClient

  init(_ client: any DNSControlClient) {
    self.client = client
  }

  @discardableResult
  func verifyCredential() async throws -> Bool {
    try await client.verifyCredential()
  }

  func checkStatus() async throws -> BlockingStatus {
    try await client.checkStatus()
  }

  func getQuerySummary() async throws -> QuerySummary {
    try await client.getQuerySummary()
  }

  func getTopBlockedDomains(limit: Int) async throws -> [BlockedDomainCount] {
    try await client.getTopBlockedDomains(limit: limit)
  }

  func getDeviceQueryCounts(limit: Int) async throws -> [DeviceQueryCount] {
    try await client.getDeviceQueryCounts(limit: limit)
  }

  func getQueryCountHistory() async throws -> [QueryCountSlot] {
    try await client.getQueryCountHistory()
  }

  func getRecentBlocked(forClientIp: String?, interval: DateInterval) async throws -> [BlockedDomain] {
    try await client.getRecentBlocked(forClientIp: forClientIp, interval: interval)
  }

  func getDomainQueryHistory(
    domains: [String], forClientIP: String, interval: DateInterval
  ) async throws -> [String: DomainQueryHistory] {
    try await client.getDomainQueryHistory(domains: domains, forClientIP: forClientIP, interval: interval)
  }

  func close() async {
    await client.close()
  }
}

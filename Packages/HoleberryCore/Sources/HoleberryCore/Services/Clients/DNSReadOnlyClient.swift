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

  var id: UUID { client.id }
  var version: ServerVersion { client.version }
  var isPasswordless: Bool {
    get async { await client.isPasswordless }
  }

  func verifyCredential() async throws {
    try await client.verifyCredential()
  }

  func checkStatus() async throws -> BlockingStatus {
    try await client.checkStatus()
  }

  func getQuerySummary() async throws -> QuerySummary {
    try await client.getQuerySummary()
  }

  func getRecentBlocked(forClientIp: String?, interval: DateInterval) async throws -> [BlockedDomain] {
    try await client.getRecentBlocked(forClientIp: forClientIp, interval: interval)
  }

  func close() async {
    await client.close()
  }
}

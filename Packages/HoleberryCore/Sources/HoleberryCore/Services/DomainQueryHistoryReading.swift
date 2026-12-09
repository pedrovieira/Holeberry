import Foundation

/// Reads query history from every configured server, keeping each server's result.
@MainActor
public protocol DomainQueryHistoryReading {
  func getDomainQueryHistory(
    domains: [String], forClientIP: String, interval: DateInterval
  ) async -> [String: [UUID: Result<DomainQueryHistory, ServerError>]]
}

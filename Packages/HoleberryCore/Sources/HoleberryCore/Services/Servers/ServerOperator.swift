import Combine
import Foundation
import OSLog

/// The app's read and blocking surface over the configured servers.
///
/// Catalog members forward to `ServerRegistry`; fan-out calls snapshot the
/// selected servers through `ServerOperationExecutor` and return one result per server.
@MainActor
public final class ServerOperator: ServerOperating, DomainQueryHistoryReading {
  private let registry: ServerRegistry
  private let connections: any ConnectionReading
  private let executor: ServerOperationExecutor
  private let logger = Logger(subsystem: Logger.appSubsystem, category: "server-operator")

  public init(registry: ServerRegistry, connections: any ConnectionReading) {
    self.registry = registry
    self.connections = connections
    self.executor = ServerOperationExecutor(registry: registry)
  }

  public var servers: [ServerConfig] { registry.servers }
  public var serversPublisher: Published<[ServerConfig]>.Publisher { registry.serversPublisher }

  public func displayLabel(for id: UUID) -> String? { registry.displayLabel(for: id) }

  /// Returns blocking status for the selected servers. Each entry carries the typed
  /// error when that server's check failed (after its own retries).
  public func getBlockingStatus(scope: ServerScope) async -> [UUID: Result<BlockingStatus, ServerError>] {
    await executor.run(scope) { try await $0.checkStatus() }
  }

  /// Single-server health check. Returns nil for an unknown server id.
  public func checkServer(id: UUID) async -> Result<BlockingStatus, ServerError>? {
    guard let connection = registry.handle(for: id)?.connection else { return nil }
    do {
      let status = try await connection.checkStatus()
      return .success(status)
    } catch {
      let serverError = error as? ServerError ?? ServerError.unknown(error.localizedDescription)
      if isCredentialFailure(serverError) && !hasStoredCredential(id: id) {
        // No saved password or token (never stored, or the keychain is unreadable):
        // surface "re-authenticate" instead of "password may have changed".
        return .failure(.missingCredential)
      }
      return .failure(serverError)
    }
  }

  /// Toggle blocking on the selected servers. Returns per-server success/failure.
  public func setBlocking(enabled: Bool, duration: TimeInterval?, scope: ServerScope) async -> [UUID: Bool] {
    let results = await executor.run(scope) { service in
      try await withRetry(.destructive) {
        try await service.setBlocking(enabled: enabled, duration: duration)
      }
    }
    return results.mapValues { result in
      if case .success = result { return true }
      return false
    }
  }

  public func getQuerySummary(scope: ServerScope) async -> [UUID: Result<QuerySummary, ServerError>] {
    await executor.run(scope) { try await $0.getQuerySummary() }
  }

  /// Reads one query-history window from every configured server. Results are
  /// keyed by domain, then server, so one server's failure stays visible for
  /// every domain instead of discarding the others.
  public func getDomainQueryHistory(
    domains: [String], forClientIP: String, interval: DateInterval
  ) async -> [String: [UUID: Result<DomainQueryHistory, ServerError>]] {
    let results = await executor.run(.all) { connection in
      try await connection.getDomainQueryHistory(
        domains: domains, forClientIP: forClientIP, interval: interval)
    }
    var histories: [String: [UUID: Result<DomainQueryHistory, ServerError>]] = [:]
    for domain in domains {
      histories[domain] = results.mapValues { result -> Result<DomainQueryHistory, ServerError> in
        switch result {
        case .success(let byDomain):
          guard let history = byDomain[domain] else {
            return .failure(.unexpectedResponse("No query history for \(domain)"))
          }
          return .success(history)
        case .failure(let error):
          return .failure(error)
        }
      }
    }
    return histories
  }

  /// Triggers a blocklist refresh (gravity) on the selected servers; unsupported ones are skipped.
  public func refreshBlocklists(scope: ServerScope) async -> [UUID: Result<Void, ServerError>] {
    let results = await executor.run(scope) { try await $0.refreshBlocklists() }
    return results.filter { entry in
      if case .failure(ServerError.unsupported) = entry.value { return false }
      return true
    }
  }

  /// Reads recent blocked queries from the selected servers. Results are keyed
  /// by server and not merged, so a failed server stays visible.
  public func getRecentBlockedResults(
    forClientIp: String?, interval: DateInterval, scope: ServerScope
  ) async -> [UUID: Result<[BlockedDomain], ServerError>] {
    await executor.run(scope) { connection in
      try await connection.getRecentBlocked(forClientIp: forClientIp, interval: interval)
    }
  }

  public func getRecentBlocked(forClientIp: String?, interval: DateInterval) async throws -> [BlockedDomain] {
    let configs = registry.servers
    let log = logger
    let allBlocked: [BlockedDomain] = try await withThrowingTaskGroup(
      of: [BlockedDomain].self
    ) { group in
      for config in configs {
        guard let connection = registry.handle(for: config.id)?.connection else { continue }
        let label = config.label ?? config.url
        group.addTask {
          do {
            return try await connection.getRecentBlocked(forClientIp: forClientIp, interval: interval)
          } catch is CancellationError {
            throw CancellationError()
          } catch {
            log.warning(
              "getRecentBlocked failed on \(label): \(ServerError.logDescription(for: error), privacy: .public)"
            )
            return []
          }
        }
      }

      var allBlocked: [BlockedDomain] = []
      for try await result in group {
        try Task.checkCancellation()
        allBlocked.append(contentsOf: result)
      }
      return allBlocked
    }
    try Task.checkCancellation()
    return Self.mergeRecentBlocked(allBlocked)
  }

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

  /// Whether the error means "the credential we tried was rejected" (as
  /// opposed to TOTP, rate limiting, or network problems).
  private func isCredentialFailure(_ error: ServerError) -> Bool {
    switch error {
    case .invalidCredentials, .unauthorized:
      return true
    case .server(let code, _) where code == 401:
      return true
    default:
      return false
    }
  }

  private func hasStoredCredential(id: UUID) -> Bool {
    (try? connections.readCredential(for: id)) != nil
  }
}

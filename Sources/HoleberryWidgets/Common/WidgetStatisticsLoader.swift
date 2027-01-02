import Foundation
import HoleberryCore
import OSLog

enum WidgetStatisticsOutcome: Sendable {
  case setupRequired
  case noServers
  case configurationChanged([ServerConfig])
  case completed(servers: [ServerConfig], batch: QueryStatisticsBatch)
}

@MainActor
struct WidgetStatisticsLoader {
  private static let logger = Logger(subsystem: Logger.appSubsystem, category: "Widget")

  func load(scope: ServerScope, detail: QueryStatisticsDetail) async -> WidgetStatisticsOutcome {
    let reader = SharedStorageReader()
    let connections: any ConnectionReading
    do {
      connections = try reader.openConnectionReader()
    } catch {
      logSetupRequired(error: error, revalidating: false)
      return .setupRequired
    }
    let client = OnDemandQueryStatisticsClient(
      connections: connections,
      urlSessionFactory: ConcreteURLSessionFactory()
    )
    let batch = await client.fetchStatistics(scope: scope, detail: detail)
    // observedAt is stamped inside the client before it closes the transports.
    logSummaryFailures(batch.results)
    logHistoryFailures(batch.histories)
    logTopBlockedFailures(batch.topBlockedDomains)

    // Migration readiness can change during the fetch. Only the saved list is
    // reread, so revalidation never opens the shared credential store again.
    let current: [ServerConfig]
    do {
      current = scope.select(from: try reader.servers())
    } catch {
      logSetupRequired(error: error, revalidating: true)
      return .setupRequired
    }
    guard current.elementsEqual(batch.servers, by: { $0.hasSameConnection(as: $1) }) else {
      return .configurationChanged(current)
    }
    guard !current.isEmpty else {
      return .noServers
    }
    return .completed(servers: current, batch: batch)
  }

  /// Logs the cause for setup guidance. Never logs credentials, response
  /// bodies, server URLs, or server UUIDs.
  private func logSetupRequired(error: any Error, revalidating: Bool) {
    let stage = revalidating ? "revalidation" : "setup"
    Self.logger.error(
      "Widget shared storage \(stage, privacy: .public) failed: \(error.localizedDescription, privacy: .public)"
    )
  }

  /// Logs the coarse failure categories.
  /// Never logs domains, credentials, response bodies, server URLs, or server UUIDs.
  private func logSummaryFailures(_ results: [UUID: Result<QuerySummary, ServerError>]) {
    logFailures(results, message: "Summary fetch failed")
  }

  private func logHistoryFailures(_ results: [UUID: Result<[QueryCountSlot], ServerError>]) {
    logFailures(results, message: "History fetch failed")
  }

  private func logTopBlockedFailures(_ results: [UUID: Result<[BlockedDomainCount], ServerError>]) {
    logFailures(results, message: "Top blocked fetch failed")
  }

  private func logFailures<Value>(
    _ results: [UUID: Result<Value, ServerError>],
    message: String
  ) {
    let failures = results.values.compactMap { result -> ServerError? in
      guard case .failure(let error) = result else { return nil }
      return error
    }
    guard !failures.isEmpty else { return }

    let categories = Set(failures.map(Self.failureCategory)).sorted().joined(separator: ",")
    let failureMessage = "\(message): failures=\(failures.count) categories=\(categories)"
    Self.logger.error("\(failureMessage, privacy: .public)")
  }

  private static func failureCategory(_ error: ServerError) -> String {
    switch error {
    case .unauthorized, .invalidCredentials, .missingCredential:
      return "credential"
    case .server(let code, _):
      return "server-\(code)"
    case .network:
      return "network"
    case .tlsUntrusted:
      return "tls"
    case .decoding, .unexpectedResponse:
      return "decoding"
    case .totpRequired:
      return "totpRequired"
    case .rateLimited, .sessionLimitReached:
      return "rateLimited"
    case .reauthenticationFailed:
      return "reauthenticationFailed"
    case .invalidDomain, .invalidServerURL, .unknown, .unsupported:
      return "other"
    }
  }
}

import Foundation
import OSLog

/// Optional per-server detail fetched after a successful summary.
public enum QueryStatisticsDetail: Equatable, Sendable {
  case none
  case history
  case topBlockedDomains(limit: Int)
}

/// Fetches query statistics for a server scope using short-lived bare clients.
@MainActor
public protocol QueryStatisticsFetching {
  func fetchStatistics(scope: ServerScope, detail: QueryStatisticsDetail) async -> QueryStatisticsBatch
}

/// The servers a statistics fetch covered, its per-server results, and when it
/// was observed. `observedAt` is stamped before the clients are closed.
public struct QueryStatisticsBatch: Sendable, Equatable {
  public let servers: [ServerConfig]
  public let results: [UUID: Result<QuerySummary, ServerError>]
  public let histories: [UUID: Result<[QueryCountSlot], ServerError>]
  public let topBlockedDomains: [UUID: Result<[BlockedDomainCount], ServerError>]
  public let observedAt: Date

  public init(
    servers: [ServerConfig],
    results: [UUID: Result<QuerySummary, ServerError>],
    histories: [UUID: Result<[QueryCountSlot], ServerError>] = [:],
    topBlockedDomains: [UUID: Result<[BlockedDomainCount], ServerError>] = [:],
    observedAt: Date
  ) {
    self.servers = servers
    self.results = results
    self.histories = histories
    self.topBlockedDomains = topBlockedDomains
    self.observedAt = observedAt
  }

  /// Query intervals ending at `observedAt`, or nil unless every server with a
  /// successful summary also has a successful history.
  public func queryIntervals(resolution: QueryCountIntervals.Resolution) -> QueryCountIntervals? {
    var successfulHistories: [[QueryCountSlot]] = []
    for (id, result) in results {
      guard case .success = result else { continue }
      guard case .success(let slots)? = histories[id] else { return nil }
      successfulHistories.append(slots)
    }
    guard !successfulHistories.isEmpty else { return nil }
    return QueryCountIntervals.make(
      histories: successfulHistories,
      endingAt: observedAt,
      resolution: resolution
    )
  }
}

private struct ServerStatisticsFetchResult: Sendable {
  let id: UUID
  let summary: Result<QuerySummary, ServerError>
  let history: Result<[QueryCountSlot], ServerError>?
  let topBlockedDomains: Result<[BlockedDomainCount], ServerError>?
}

private struct FetchedServerStatistics: Sendable {
  let summaries: [UUID: Result<QuerySummary, ServerError>]
  let histories: [UUID: Result<[QueryCountSlot], ServerError>]
  let topBlockedDomains: [UUID: Result<[BlockedDomainCount], ServerError>]
}

/// Reads connections, builds bare clients, fetches each server's summary and
/// requested detail in parallel, and closes every client before returning. Keeps
/// no state between calls: each call builds and closes its own clients.
@MainActor
public final class OnDemandQueryStatisticsClient: QueryStatisticsFetching {
  private let connections: any ConnectionReading
  private let clientFactory: any DNSClientFactory
  private let clientBuilder: ClientBuilder
  private let now: () -> Date
  private let logger = Logger(subsystem: Logger.appSubsystem, category: "statistics-client")

  init(
    connections: any ConnectionReading,
    clientFactory: any DNSClientFactory,
    urlSessionFactory: any URLSessionFactory,
    now: @escaping () -> Date = Date.init
  ) {
    self.connections = connections
    self.clientFactory = clientFactory
    self.clientBuilder = ClientBuilder(urlSessionFactory: urlSessionFactory)
    self.now = now
  }

  /// Creates a client that builds production clients for each server over the caller's sessions.
  public convenience init(connections: any ConnectionReading, urlSessionFactory: any URLSessionFactory) {
    self.init(
      connections: connections,
      clientFactory: ConcreteDNSClientFactory(authSessionFactory: ConcreteAuthSessionFactory()),
      urlSessionFactory: urlSessionFactory
    )
  }

  public func fetchStatistics(
    scope: ServerScope,
    detail: QueryStatisticsDetail
  ) async -> QueryStatisticsBatch {
    let allServers = connections.loadServers()
    let servers = scope.select(from: allServers)
    guard !servers.isEmpty else {
      return QueryStatisticsBatch(servers: [], results: [:], histories: [:], observedAt: now())
    }

    let build = buildReadClients(for: servers)
    let builtClients = build.clients
    var results: [UUID: Result<QuerySummary, ServerError>] = build.failures.mapValues {
      Result<QuerySummary, ServerError>.failure($0)
    }
    let fetched = await fetchServerResults(clients: builtClients, detail: detail)
    results.merge(fetched.summaries) { _, fetched in fetched }
    let histories = fetched.histories
    let topBlockedDomains = fetched.topBlockedDomains

    let observedAt = now()
    await Task {
      await withTaskGroup(of: Void.self) { group in
        for (_, client) in builtClients {
          group.addTask {
            await client.close()
          }
        }
      }
    }.value

    return QueryStatisticsBatch(
      servers: servers,
      results: results,
      histories: histories,
      topBlockedDomains: topBlockedDomains,
      observedAt: observedAt
    )
  }

  private func fetchServerResults(
    clients: [(id: UUID, client: any DNSReadClient)],
    detail: QueryStatisticsDetail
  ) async -> FetchedServerStatistics {
    await withTaskGroup(of: ServerStatisticsFetchResult.self) { group in
      for (id, client) in clients {
        group.addTask {
          await Self.fetchServer(id: id, client: client, detail: detail)
        }
      }
      var summaries: [UUID: Result<QuerySummary, ServerError>] = [:]
      var histories: [UUID: Result<[QueryCountSlot], ServerError>] = [:]
      var topBlockedDomains: [UUID: Result<[BlockedDomainCount], ServerError>] = [:]
      for await fetched in group {
        summaries[fetched.id] = fetched.summary
        if let history = fetched.history {
          histories[fetched.id] = history
        }
        if let topBlocked = fetched.topBlockedDomains {
          topBlockedDomains[fetched.id] = topBlocked
        }
      }
      return FetchedServerStatistics(
        summaries: summaries,
        histories: histories,
        topBlockedDomains: topBlockedDomains
      )
    }
  }

  private static func fetchServer(
    id: UUID,
    client: any DNSReadClient,
    detail: QueryStatisticsDetail
  ) async -> ServerStatisticsFetchResult {
    do {
      let summary = try await client.getQuerySummary()
      switch detail {
      case .none:
        return ServerStatisticsFetchResult(
          id: id, summary: .success(summary), history: nil, topBlockedDomains: nil)
      case .history:
        let history: Result<[QueryCountSlot], ServerError>
        do {
          history = .success(try await client.getQueryCountHistory())
        } catch {
          history = .failure(Self.serverError(from: error))
        }
        return ServerStatisticsFetchResult(
          id: id, summary: .success(summary), history: history, topBlockedDomains: nil)
      case .topBlockedDomains(let limit):
        let topBlockedDomains: Result<[BlockedDomainCount], ServerError>
        do {
          topBlockedDomains = .success(try await client.getTopBlockedDomains(limit: limit))
        } catch {
          topBlockedDomains = .failure(Self.serverError(from: error))
        }
        return ServerStatisticsFetchResult(
          id: id, summary: .success(summary), history: nil, topBlockedDomains: topBlockedDomains)
      }
    } catch {
      return ServerStatisticsFetchResult(
        id: id,
        summary: .failure(Self.serverError(from: error)),
        history: nil,
        topBlockedDomains: nil
      )
    }
  }

  private static func serverError(from error: any Error) -> ServerError {
    error as? ServerError ?? .unknown(error.localizedDescription)
  }

  /// Builds one read-only client per server and reports servers whose client
  /// cannot be built. Internal so tests can pin that every returned client is a
  /// `DNSReadOnlyClient`.
  func buildReadClients(
    for servers: [ServerConfig]
  ) -> (
    clients: [(id: UUID, client: any DNSReadClient)],
    failures: [UUID: ServerError]
  ) {
    var clients: [(id: UUID, client: any DNSReadClient)] = []
    var failures: [UUID: ServerError] = [:]

    for server in servers {
      let credential: String
      do {
        credential = try connections.readCredential(for: server.id) ?? ""
      } catch {
        logger.warning("Credential read failed; using empty credential")
        credential = ""
      }

      do {
        let built = try clientBuilder.buildClient(
          using: clientFactory,
          config: server,
          credential: credential
        )
        clients.append((server.id, DNSReadOnlyClient(built)))
      } catch {
        failures[server.id] = error as? ServerError ?? .unknown(error.localizedDescription)
      }
    }

    return (clients, failures)
  }
}

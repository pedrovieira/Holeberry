import Foundation
import OSLog

/// Fetches query statistics for a server scope using short-lived bare clients.
@MainActor
public protocol QueryStatisticsFetching {
  func fetchStatistics(scope: ServerScope) async -> QueryStatisticsBatch
}

/// The servers a statistics fetch covered, its per-server results, and when it
/// was observed. `observedAt` is stamped before the clients are closed.
public struct QueryStatisticsBatch: Sendable, Equatable {
  public let servers: [ServerConfig]
  public let results: [UUID: Result<QuerySummary, PiholeError>]
  public let observedAt: Date

  public init(
    servers: [ServerConfig],
    results: [UUID: Result<QuerySummary, PiholeError>],
    observedAt: Date
  ) {
    self.servers = servers
    self.results = results
    self.observedAt = observedAt
  }
}

/// Reads connections, builds bare clients, fetches each server's summary in
/// parallel, and closes every client before returning. Keeps no state between
/// calls: each call builds and closes its own clients.
@MainActor
public final class OnDemandQueryStatisticsClient: QueryStatisticsFetching {
  private let connections: any ConnectionReading
  private let clientFactory: any PiholeClientFactory
  private let clientBuilder: ClientBuilder
  private let now: () -> Date
  private let logger = Logger(subsystem: Logger.appSubsystem, category: "statistics-client")

  public init(
    connections: any ConnectionReading,
    clientFactory: any PiholeClientFactory,
    urlSessionFactory: any URLSessionFactory,
    now: @escaping () -> Date = Date.init
  ) {
    self.connections = connections
    self.clientFactory = clientFactory
    self.clientBuilder = ClientBuilder(urlSessionFactory: urlSessionFactory)
    self.now = now
  }

  public func fetchStatistics(scope: ServerScope) async -> QueryStatisticsBatch {
    let allServers = connections.loadServers()
    let servers = scope.select(from: allServers)
    guard !servers.isEmpty else {
      return QueryStatisticsBatch(servers: [], results: [:], observedAt: now())
    }

    let trustedHosts = Set(allServers.compactMap { URL(string: $0.url)?.host })

    var builtClients: [(id: UUID, client: any PiholeAPIProviding)] = []
    var results: [UUID: Result<QuerySummary, PiholeError>] = [:]

    for server in servers {
      let credential: String
      do {
        credential = try connections.readCredential(for: server.id) ?? ""
      } catch {
        logger.warning("Credential read failed; using empty credential")
        credential = ""
      }

      do {
        let client = try clientBuilder.buildClient(
          using: clientFactory,
          config: server,
          credential: credential,
          trustedHosts: trustedHosts
        )
        builtClients.append((server.id, client))
      } catch {
        results[server.id] = .failure(error as? PiholeError ?? .unknown(error.localizedDescription))
      }
    }

    let fetchedResults = await withTaskGroup(
      of: (UUID, Result<QuerySummary, PiholeError>).self
    ) { group in
      for (id, client) in builtClients {
        group.addTask {
          do {
            return (id, .success(try await client.getQuerySummary()))
          } catch {
            return (id, .failure(error as? PiholeError ?? .unknown(error.localizedDescription)))
          }
        }
      }
      var values: [UUID: Result<QuerySummary, PiholeError>] = [:]
      for await (id, result) in group {
        values[id] = result
      }
      return values
    }
    results.merge(fetchedResults) { _, fetched in fetched }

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

    return QueryStatisticsBatch(servers: servers, results: results, observedAt: observedAt)
  }
}

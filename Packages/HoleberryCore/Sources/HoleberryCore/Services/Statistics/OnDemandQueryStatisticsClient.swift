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
  public let results: [UUID: Result<QuerySummary, ServerError>]
  public let observedAt: Date

  public init(
    servers: [ServerConfig],
    results: [UUID: Result<QuerySummary, ServerError>],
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

  /// Creates a client that builds production clients for each server.
  public convenience init(connections: any ConnectionReading) {
    self.init(
      connections: connections,
      clientFactory: ConcreteDNSClientFactory(authSessionFactory: ConcreteAuthSessionFactory()),
      urlSessionFactory: ConcreteURLSessionFactory()
    )
  }

  public func fetchStatistics(scope: ServerScope) async -> QueryStatisticsBatch {
    let allServers = connections.loadServers()
    let servers = scope.select(from: allServers)
    guard !servers.isEmpty else {
      return QueryStatisticsBatch(servers: [], results: [:], observedAt: now())
    }

    var builtClients: [(id: UUID, client: any DNSReadClient)] = []
    var results: [UUID: Result<QuerySummary, ServerError>] = [:]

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
        builtClients.append((server.id, ReadOnlyClient(built)))
      } catch {
        results[server.id] = .failure(error as? ServerError ?? .unknown(error.localizedDescription))
      }
    }

    let fetchedResults = await withTaskGroup(
      of: (UUID, Result<QuerySummary, ServerError>).self
    ) { group in
      for (id, client) in builtClients {
        group.addTask {
          do {
            return (id, .success(try await client.getQuerySummary()))
          } catch {
            return (id, .failure(error as? ServerError ?? .unknown(error.localizedDescription)))
          }
        }
      }
      var values: [UUID: Result<QuerySummary, ServerError>] = [:]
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

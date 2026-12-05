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

    let build = buildReadClients(for: servers)
    let builtClients = build.clients
    var results: [UUID: Result<QuerySummary, ServerError>] = build.failures.mapValues {
      Result<QuerySummary, ServerError>.failure($0)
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

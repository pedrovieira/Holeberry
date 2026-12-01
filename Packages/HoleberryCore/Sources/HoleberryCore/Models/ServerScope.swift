import Foundation

/// The configured servers targeted by a manager operation.
public enum ServerScope: Equatable, Sendable {
  /// Every configured server.
  case all
  /// One server by identifier, whether or not it is still configured.
  case server(UUID)
  /// No server. A selection that cannot name a server targets nothing, so
  /// operations over it contact no server and produce no result.
  case noTarget
}

extension ServerScope {
  /// Servers this scope selects, in saved order.
  public func select(from servers: [ServerConfig]) -> [ServerConfig] {
    switch self {
    case .all:
      return servers
    case .server(let id):
      guard let server = servers.first(where: { $0.id == id }) else { return [] }
      return [server]
    case .noTarget:
      return []
    }
  }
}

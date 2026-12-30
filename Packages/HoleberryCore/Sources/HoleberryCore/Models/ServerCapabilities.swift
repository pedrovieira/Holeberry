public struct ServerCapabilities: Sendable, Equatable {
  public enum Availability: Sendable, Equatable {
    case available
    case unavailable(reason: String)

    public var isAvailable: Bool {
      switch self {
      case .available: return true
      case .unavailable: return false
      }
    }
  }

  /// Trigger a blocklist refresh ("gravity" on Pi-hole).
  public let blocklistRefresh: Availability
  /// Short kind label for connection cards, e.g. "v5", "v6".
  public let kindLabel: String
  /// Path appended to the server URL to open its web page.
  public let webPagePath: String
  /// Whether temporary domain unblocks are supported.
  public let domainUnblock: Availability
}

extension ServerConfig {
  /// Pure: no network, no storage. Each adapter declares its own capabilities.
  public var capabilities: ServerCapabilities {
    switch kind {
    case .pihole(.v5): return PiholeV5Service.capabilities
    case .pihole(.v6): return PiholeV6Service.capabilities
    }
  }

  /// Full product name for replies, e.g. "Pi-hole v5".
  var typeName: String {
    switch kind {
    case .pihole(.v5): return "Pi-hole v5"
    case .pihole(.v6): return "Pi-hole v6"
    }
  }
}

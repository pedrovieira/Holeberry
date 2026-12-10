import Foundation

/// Pure rules for the connection list. No storage, no network, no views.
public enum ConnectionListRules {
  /// The connection slot count the list enforces.
  ///
  /// Core keeps the same limit privately in `ServerLifecycleCoordinator`; this
  /// keeps today's hard-coded value so behaviour does not change (row 70).
  public static let maxConnections = 2

  /// What the available-instances section shows.
  public enum AvailableSection: Equatable, Sendable {
    case slotsFilled
    case scanning
    case noneFound
    case instances
  }

  /// The discovered instances that no saved server covers, in input order.
  ///
  /// A server hides an instance when its URL host equals the address
  /// (case-sensitive), or, for a URL without a host, when the raw URL contains
  /// the address (rows 66-69).
  public static func unconfiguredInstances<T>(
    _ instances: [T],
    address: (T) -> String,
    servers: [ServerConfig]
  ) -> [T] {
    instances.filter { instance in
      let instanceAddress = address(instance)
      return !servers.contains { server in
        guard let host = URLComponents(string: server.url)?.host else {
          return server.url.contains(instanceAddress)
        }
        return host == instanceAddress
      }
    }
  }

  public static func canAddConnection(serverCount: Int) -> Bool {
    serverCount < maxConnections
  }

  public static func shouldScan(serverCount: Int) -> Bool {
    serverCount < maxConnections
  }

  /// Whether the list shows its "maximum connections reached" row (row 73).
  public static func showsMaxConnectionsMessage(serverCount: Int) -> Bool {
    serverCount >= maxConnections
  }

  /// The available-instances section. Filled slots win over every other state
  /// (row 71).
  public static func availableSection(
    serverCount: Int,
    isScanning: Bool,
    hasInstances: Bool
  ) -> AvailableSection {
    if serverCount >= maxConnections { return .slotsFilled }
    if hasInstances { return .instances }
    return isScanning ? .scanning : .noneFound
  }

  /// The form prefill for a discovered instance (row 72).
  public static func prefillURL(for address: String) -> String {
    "http://\(address)"
  }
}

import Combine
import Foundation

/// One server's live connection and domain-unblock coordinator.
///
/// Internal: no public API may return a `ServerHandle`, its `ServerConnection`,
/// or a registry-held client. `PiholeServiceFactory.buildClient` is the stated
/// exception until phase 5.
@MainActor
struct ServerHandle {
  let connection: ServerConnection
  let unblocks: DomainUnblockCoordinator
}

/// The configured servers and their live connection and coordinator per server.
///
/// The configuration in `servers` is the source of truth for each server's
/// label, URL, and version. Only `ServerLifecycleCoordinator` changes the
/// registry; every other type reads it through `ServerCatalog` or
/// `snapshot(_:)`.
@MainActor
public final class ServerRegistry: ServerCatalog {
  @Published public private(set) var servers: [ServerConfig] = []
  private var handles: [UUID: ServerHandle] = [:]

  public init() {}

  public var serversPublisher: Published<[ServerConfig]>.Publisher { $servers }

  /// Returns the saved label or hostname for a known server, or nil for an unknown ID.
  public func displayLabel(for id: UUID) -> String? {
    servers.first { $0.id == id }?.displayName
  }

  // MARK: - Internal registry access

  /// Internal to HoleberryCore: Core services read handles through this; the app target never sees a handle.
  func handle(for id: UUID) -> ServerHandle? {
    handles[id]
  }

  /// Internal to HoleberryCore: Core services read handles through this; the app target never sees a handle.
  func snapshot(_ scope: ServerScope) -> [(id: UUID, handle: ServerHandle?)] {
    switch scope {
    case .all:
      return servers.map { (id: $0.id, handle: handles[$0.id]) }
    case .server(let id):
      let isConfigured = servers.contains { $0.id == id }
      return [(id: id, handle: isConfigured ? handles[id] : nil)]
    case .noTarget:
      return []
    }
  }

  /// Internal to HoleberryCore: only `ServerLifecycleCoordinator` may call this.
  func replaceAll(_ configs: [ServerConfig], handles: [UUID: ServerHandle]) {
    self.handles = handles
    servers = configs
  }

  /// Internal to HoleberryCore: only `ServerLifecycleCoordinator` may call this.
  func append(_ config: ServerConfig, handle: ServerHandle) {
    handles[config.id] = handle
    servers += [config]
  }

  /// Internal to HoleberryCore: only `ServerLifecycleCoordinator` may call this.
  func update(_ config: ServerConfig) {
    guard let index = servers.firstIndex(where: { $0.id == config.id }) else { return }
    var updated = servers
    updated[index] = config
    servers = updated
  }

  /// Internal to HoleberryCore: only `ServerLifecycleCoordinator` may call this.
  func attachHandle(_ handle: ServerHandle, for id: UUID) {
    guard servers.contains(where: { $0.id == id }), handles[id] == nil else {
      preconditionFailure("A server must be configured and handle-less before a handle is attached")
    }
    handles[id] = handle
  }

  /// Internal to HoleberryCore: only `ServerLifecycleCoordinator` may call this.
  func remove(id: UUID) -> ServerHandle? {
    guard servers.contains(where: { $0.id == id }) else { return nil }
    let handle = handles.removeValue(forKey: id)
    servers = servers.filter { $0.id != id }
    return handle
  }

  /// Internal to HoleberryCore: only `ServerLifecycleCoordinator` may call this.
  func removeAllHandles() -> [ServerHandle] {
    let removed = Array(handles.values)
    handles.removeAll()
    return removed
  }
}

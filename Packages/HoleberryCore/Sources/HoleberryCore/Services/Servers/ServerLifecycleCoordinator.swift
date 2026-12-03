import Foundation
import OSLog

/// Applies server configuration changes to the registry and the connection store.
///
/// The coordinator is the only writer of both. It loads the saved servers in an
/// explicit, idempotent `start()` and keeps one decorated handle per server,
/// swapping only the client inside a handle when an edit needs a new connection.
@MainActor
public final class ServerLifecycleCoordinator: ServerLifecycleManaging {
  let registry: ServerRegistry
  let connections: any ConnectionStoring
  let serviceFactory: any PiholeServiceFactory
  let builder: ClientBuilder
  let versionDetector: any PiholeVersionDetecting
  private let allowsServerChanges: Bool
  private let maxServers: Int
  private let persistentChangeHandler: () -> Void
  let logger = Logger(subsystem: Logger.appSubsystem, category: "server-lifecycle")
  private var reservedSlots = 0
  private var started = false
  /// Set by `closeAll()`. Shutdown is final: no mutator may attach or build a handle.
  private var isClosing = false
  /// The single drain started by the first `closeAll()`. Overlapping callers await it.
  private var closeAllTask: Task<Void, Never>?

  public init(
    registry: ServerRegistry,
    connections: any ConnectionStoring,
    serviceFactory: any PiholeServiceFactory,
    urlSessionFactory: any URLSessionFactory,
    versionDetector: any PiholeVersionDetecting,
    allowsServerChanges: Bool,
    maxServers: Int = 2,
    persistentChangeHandler: @escaping () -> Void = {}
  ) {
    self.registry = registry
    self.connections = connections
    self.serviceFactory = serviceFactory
    self.builder = ClientBuilder(urlSessionFactory: urlSessionFactory)
    self.versionDetector = versionDetector
    self.allowsServerChanges = allowsServerChanges
    self.maxServers = maxServers
    self.persistentChangeHandler = persistentChangeHandler
  }

  /// Loads the saved servers and builds their handles once. It does not probe
  /// servers; a handle restored with saved temporary unblocks reconciles them
  /// with one allow-list request.
  public func start() {
    guard !isClosing else { return }
    guard !started else { return }
    started = true

    let configs = connections.loadServers()
    logger.debug("loadServers: found \(configs.count) configs")
    if configs.isEmpty {
      logger.debug("loadServers: Defaults returned empty — no persisted servers")
    }

    var handles: [UUID: any PiholeServiceProviding] = [:]
    for config in configs {
      // Build the service even without a stored credential (using an empty
      // one): the health check then fails as an auth error and the UI can
      // offer a "Re-authenticate" affordance instead of "unreachable".
      let credential = (try? connections.readCredential(for: config.id)) ?? ""
      guard ServerConfig.validatedURL(config.url) != nil else { continue }
      if let handle = try? builder.buildService(using: serviceFactory, config: config, credential: credential) {
        handles[config.id] = handle
      }
    }

    registry.replaceAll(configs, handles: handles)
  }

  // MARK: - Server CRUD

  public func addServer(label: String?, icon: String? = nil, url: String, credential: String) async throws {
    start()
    guard !isClosing else {
      throw HoleberryError.storageUnavailable
    }
    guard allowsServerChanges else {
      throw HoleberryError.storageUnavailable
    }

    guard registry.servers.count + reservedSlots < maxServers else {
      throw HoleberryError.maxServersReached(max: maxServers)
    }

    reservedSlots += 1
    defer { reservedSlots -= 1 }

    let normalizedURL = ServerConfig.normalizedURL(url)
    guard ServerConfig.validatedURL(normalizedURL) != nil else {
      throw PiholeError.invalidServerURL
    }

    let version = try await detectVersion(url: normalizedURL)

    guard !isClosing else {
      throw HoleberryError.storageUnavailable
    }

    let config = ServerConfig(
      label: label,
      icon: icon,
      url: normalizedURL,
      version: version
    )
    let service = try builder.buildService(using: serviceFactory, config: config, credential: credential)

    do {
      try await service.verifyCredential()
      let isPasswordless = await service.isPasswordless
      guard !isClosing else {
        throw HoleberryError.storageUnavailable
      }

      if isPasswordless || credential.isEmpty {
        try? connections.deleteCredential(for: config.id)
      } else {
        try connections.saveCredential(credential, for: config.id)
      }
    } catch {
      // The service owns its transport; close discards it, so a failed add
      // leaves no session behind.
      await service.close()
      throw error
    }

    registry.append(config, handle: service)
    saveServers()

    logger.info("Added server: \(config.label ?? config.url, privacy: .public)")
    persistentChangeHandler()
  }

  /// Returns false without changing anything if the URL is invalid, a replacement
  /// build fails, credential persistence fails, or edits are unavailable.
  @discardableResult
  public func updateServer(
    id: UUID,
    label: String?,
    icon: String? = nil,
    url: String,
    credential: String?,
    version: ServerVersion? = nil
  ) -> Bool {
    start()
    guard !isClosing else { return false }

    guard allowsServerChanges, let current = registry.servers.first(where: { $0.id == id }) else {
      return false
    }

    // Keep an unchanged URL verbatim: a label/icon edit, a re-authentication, or surrounding
    // whitespace must not rewrite a legacy stored URL.
    let trimmedURL = url.trimmingCharacters(in: .whitespacesAndNewlines)
    let resolvedURL = trimmedURL == current.url ? current.url : ServerConfig.normalizedURL(url)
    guard ServerConfig.validatedURL(resolvedURL) != nil else { return false }

    let existingHandle = registry.handle(for: id)

    let updated = ServerConfig(
      id: current.id,
      label: label ?? current.label,
      icon: icon,
      url: resolvedURL,
      version: version ?? current.version,
      connectionRevision: current.connectionRevision
    )

    if let existingHandle {
      guard updateExistingHandle(existingHandle, current: current, updated: updated, credential: credential) else {
        return false
      }
    } else {
      guard attachNewHandle(config: updated, credential: credential) else {
        return false
      }
    }

    saveServers()
    logger.info("Updated server: \(label ?? resolvedURL, privacy: .public)")
    persistentChangeHandler()
    return true
  }

  @discardableResult
  public func deleteServer(id: UUID) -> Bool {
    start()
    guard !isClosing, allowsServerChanges else { return false }
    do {
      try connections.removeServer(id: id)
    } catch {
      logger.error("Server removal failed: \(error.localizedDescription, privacy: .public)")
      return false
    }
    let hadServer = registry.servers.contains { $0.id == id }
    if let handle = registry.remove(id: id) {
      Task { await handle.close() }
    }
    logger.info("Deleted server: \(id.uuidString, privacy: .public)")
    if hadServer {
      persistentChangeHandler()
    }
    return true
  }

  public func hasStoredCredential(id: UUID) -> Bool {
    (try? connections.readCredential(for: id)) != nil
  }

  /// Closes every handle concurrently. The saved configurations stay.
  /// Shutdown is final: later edits are refused. Overlapping calls wait for the
  /// same drain. Cancelling the caller cancels the shared drain.
  public func closeAll() async {
    isClosing = true
    if closeAllTask == nil {
      closeAllTask = Task { [registry] in
        await withTaskGroup(of: Void.self) { group in
          for handle in registry.removeAllHandles() {
            group.addTask {
              await handle.close()
            }
          }
        }
      }
    }
    guard let drainTask = closeAllTask else { return }
    await withTaskCancellationHandler {
      await drainTask.value
    } onCancel: {
      drainTask.cancel()
    }
  }
}

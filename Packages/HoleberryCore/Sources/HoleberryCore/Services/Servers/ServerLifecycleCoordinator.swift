import Foundation
import OSLog

/// Applies server configuration changes to the registry and the connection store.
///
/// The coordinator is the only writer of both. It loads the saved servers in an
/// explicit, idempotent `start()` and keeps one connection and one domain-unblock
/// coordinator per server, swapping only the client inside a connection when an
/// edit needs a new connection.
@MainActor
public final class ServerLifecycleCoordinator: ServerLifecycleManaging {
  let registry: ServerRegistry
  let connections: any ConnectionStoring
  let clientFactory: any DNSClientFactory
  let builder: ClientBuilder
  let versionDetector: any PiholeVersionDetecting
  let certificateProbe: any CertificateProbing
  /// Drives certificate-trust backfill while any HTTPS server has no decision.
  let trustScheduler: any PollScheduler
  let trustProbeInterval: TimeInterval
  let tempUnblockStore: any TempUnblockStoring
  let unblockPolicyFactory: any DomainUnblockPolicyFactory
  /// Timing and notification seams for every unblock coordinator this
  /// coordinator builds. Production uses the defaults.
  let unblockNotificationCenter: NotificationCenter
  let unblockRetrySleep: @Sendable (Duration) async throws -> Void
  let unblockSleep: (TimeInterval) async throws -> Void
  let allowsServerChanges: Bool
  private let maxServers: Int
  let persistentChangeHandler: () -> Void
  let logger = Logger(subsystem: Logger.appSubsystem, category: "server-lifecycle")
  private var reservedSlots = 0
  /// In-memory trust-probe generations, one per server. A URL edit bumps the
  /// value so a probe started before the edit cannot persist its result.
  private(set) var trustGenerations: [UUID: Int] = [:]
  private var started = false
  /// Set by `closeAll()`. Shutdown is final: no mutator may attach or build a handle.
  private var isClosing = false
  /// Read-only view for the connection helpers in the extension.
  var isShuttingDown: Bool { isClosing }
  /// The current trust-probe generation for a server; unset servers start at 0.
  func trustGeneration(for id: UUID) -> Int {
    trustGenerations[id, default: 0]
  }
  /// The single drain started by the first `closeAll()`. Overlapping callers await it.
  private var closeAllTask: Task<Void, Never>?

  init(
    registry: ServerRegistry,
    connections: any ConnectionStoring,
    clientFactory: any DNSClientFactory,
    urlSessionFactory: any URLSessionFactory,
    versionDetector: any PiholeVersionDetecting,
    certificateProbe: any CertificateProbing,
    trustScheduler: any PollScheduler,
    trustProbeInterval: TimeInterval = 30,
    tempUnblockStore: any TempUnblockStoring,
    unblockPolicyFactory: any DomainUnblockPolicyFactory,
    unblockNotificationCenter: NotificationCenter = .default,
    unblockRetrySleep: @escaping @Sendable (Duration) async throws -> Void = {
      try await ContinuousClock().sleep(for: $0)
    },
    unblockSleep: @escaping (TimeInterval) async throws -> Void = { try await sleepForSeconds($0) },
    allowsServerChanges: Bool,
    maxServers: Int = 2,
    persistentChangeHandler: @escaping () -> Void = {}
  ) {
    self.registry = registry
    self.connections = connections
    self.clientFactory = clientFactory
    self.builder = ClientBuilder(urlSessionFactory: urlSessionFactory)
    self.versionDetector = versionDetector
    self.certificateProbe = certificateProbe
    self.trustScheduler = trustScheduler
    self.trustProbeInterval = trustProbeInterval
    self.tempUnblockStore = tempUnblockStore
    self.unblockPolicyFactory = unblockPolicyFactory
    self.unblockNotificationCenter = unblockNotificationCenter
    self.unblockRetrySleep = unblockRetrySleep
    self.unblockSleep = unblockSleep
    self.allowsServerChanges = allowsServerChanges
    self.maxServers = maxServers
    self.persistentChangeHandler = persistentChangeHandler
  }

  /// Creates a coordinator with the production client factory, transport, and version detector.
  public convenience init(
    registry: ServerRegistry,
    connections: any ConnectionStoring,
    tempUnblockStore: any TempUnblockStoring,
    allowsServerChanges: Bool,
    maxServers: Int = 2,
    persistentChangeHandler: @escaping () -> Void = {}
  ) {
    self.init(
      registry: registry,
      connections: connections,
      clientFactory: ConcreteDNSClientFactory(authSessionFactory: ConcreteAuthSessionFactory()),
      urlSessionFactory: ConcreteURLSessionFactory(),
      versionDetector: PiholeVersionDetector(),
      certificateProbe: ConcreteCertificateProbe(),
      trustScheduler: TaskPollScheduler(),
      tempUnblockStore: tempUnblockStore,
      unblockPolicyFactory: ConcreteDomainUnblockPolicyFactory(),
      allowsServerChanges: allowsServerChanges,
      maxServers: maxServers,
      persistentChangeHandler: persistentChangeHandler
    )
  }

  /// Builds the unblock coordinator for a fresh connection, picking the
  /// server's policy from its version. Internal so the connection helpers in
  /// the extension can call it.
  func makeUnblockCoordinator(
    serverID: UUID,
    version: ServerVersion,
    connection: ServerConnection
  ) -> DomainUnblockCoordinator {
    DomainUnblockCoordinator(
      serverID: serverID,
      connection: connection,
      store: tempUnblockStore,
      policy: unblockPolicyFactory.makePolicy(for: version),
      notificationCenter: unblockNotificationCenter,
      retrySleep: unblockRetrySleep,
      sleep: unblockSleep
    )
  }

  /// Loads the saved servers and builds one connection and one coordinator per
  /// server. It sends no requests and restores no temporary unblocks;
  /// `DomainUnblockService.start()` does that.
  public func start() {
    guard !isClosing else { return }
    guard !started else { return }
    started = true

    let configs = connections.loadServers()
    logger.debug("loadServers: found \(configs.count) configs")
    if configs.isEmpty {
      logger.debug("loadServers: Defaults returned empty — no persisted servers")
    }

    var handles: [UUID: ServerHandle] = [:]
    for config in configs {
      // Build the client even without a stored credential (using an empty
      // one): the health check then fails as an auth error and the UI can
      // offer a "Re-authenticate" affordance instead of "unreachable".
      let credential = (try? connections.readCredential(for: config.id)) ?? ""
      guard ServerConfig.validatedURL(config.url) != nil else { continue }
      if let client = try? builder.buildClient(using: clientFactory, config: config, credential: credential) {
        let connection = ServerConnection(client: client)
        handles[config.id] = ServerHandle(
          connection: connection,
          unblocks: makeUnblockCoordinator(
            serverID: config.id,
            version: config.version,
            connection: connection)
        )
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
    guard let validatedURL = ServerConfig.validatedURL(normalizedURL) else {
      throw ServerError.invalidServerURL
    }

    // Probe before version detection so a self-signed server can be pinned and
    // then detected through the same pin.
    let trust = try await certificateTrust(for: validatedURL)
    let version = try await detectVersion(url: normalizedURL, pin: trust?.pinnedCertificateSHA256)

    guard !isClosing else {
      throw HoleberryError.storageUnavailable
    }

    let config = ServerConfig(
      label: label,
      icon: icon,
      url: normalizedURL,
      version: version,
      trust: trust
    )
    let client = try builder.buildClient(using: clientFactory, config: config, credential: credential)

    do {
      let isPasswordless = try await client.verifyCredential()
      guard !isClosing else {
        throw HoleberryError.storageUnavailable
      }

      if isPasswordless || credential.isEmpty {
        try? connections.deleteCredential(for: config.id)
      } else {
        try connections.saveCredential(credential, for: config.id)
      }
    } catch {
      // The client owns its transport; close discards it, so a failed add
      // leaves no session behind.
      await client.close()
      throw error
    }

    let connection = ServerConnection(client: client)
    let handle = ServerHandle(
      connection: connection,
      unblocks: makeUnblockCoordinator(
        serverID: config.id,
        version: config.version,
        connection: connection)
    )
    registry.append(config, handle: handle)
    handle.unblocks.start()
    saveServers()

    logger.info("Added server: \(config.label ?? config.url, privacy: .public)")
    persistentChangeHandler()
  }

  /// Returns false without changing anything if the URL is invalid, the version changes,
  /// a replacement build fails, credential persistence fails, or edits are unavailable.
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

    if let version, version != current.version {
      logger.error("Server update refused: version change")
      return false
    }

    // Keep an unchanged URL verbatim: a label/icon edit, a re-authentication, or surrounding
    // whitespace must not rewrite a legacy stored URL.
    let trimmedURL = url.trimmingCharacters(in: .whitespacesAndNewlines)
    let resolvedURL = trimmedURL == current.url ? current.url : ServerConfig.normalizedURL(url)
    guard let validatedURL = ServerConfig.validatedURL(resolvedURL) else { return false }
    let urlChanged = resolvedURL != current.url

    let existingHandle = registry.handle(for: id)

    let updated = ServerConfig(
      id: current.id,
      label: label ?? current.label,
      icon: icon,
      url: resolvedURL,
      version: version ?? current.version,
      connectionRevision: current.connectionRevision,
      // A changed URL invalidates the old trust decision; the probe below refreshes it.
      trust: urlChanged ? nil : current.trust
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

    if urlChanged {
      trustGenerations[id, default: 0] += 1
    }
    saveServers()
    // A URL change restarts the loop so the edited server is probed at once.
    // An edit that keeps a decision never probes.
    if updated.trust == nil, validatedURL.scheme?.lowercased() == "https" {
      if urlChanged {
        restartTrustBackfill()
      } else {
        startTrustBackfill()
      }
    }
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
    trustGenerations[id] = nil
    let wasConfigured = registry.servers.contains { $0.id == id }
    if let handle = registry.remove(id: id) {
      Task {
        await handle.unblocks.revertAndForget()
        await handle.connection.close()
      }
    } else if wasConfigured {
      // A configured server without a handle (bad stored URL) has no usable
      // URL to revert through; forget its records without a request.
      tempUnblockStore.removeTemporaryUnblocks(for: id)
    }
    logger.info("Deleted server: \(id.uuidString, privacy: .public)")
    if wasConfigured {
      persistentChangeHandler()
    }
    return true
  }

  public func hasStoredCredential(id: UUID) -> Bool {
    (try? connections.readCredential(for: id)) != nil
  }

  /// Stops every coordinator, then closes every connection concurrently. The
  /// saved configurations stay. Shutdown is final: later edits are refused.
  /// Overlapping calls wait for the same drain. Cancelling the caller cancels
  /// the shared drain.
  public func closeAll() async {
    isClosing = true
    trustScheduler.stop()
    if closeAllTask == nil {
      closeAllTask = Task { [registry] in
        let handles = registry.removeAllHandles()
        for handle in handles {
          handle.unblocks.stop()
        }
        await withTaskGroup(of: Void.self) { group in
          for handle in handles {
            group.addTask {
              await handle.connection.close()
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

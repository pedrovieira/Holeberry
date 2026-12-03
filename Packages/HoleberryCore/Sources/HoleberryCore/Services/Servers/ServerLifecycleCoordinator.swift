import Foundation
import OSLog

/// Applies server configuration changes to the registry and the connection store.
///
/// The coordinator is the only writer of both. It loads the saved servers in an
/// explicit, idempotent `start()` and keeps one decorated handle per server,
/// swapping only the client inside a handle when an edit needs a new connection.
@MainActor
public final class ServerLifecycleCoordinator: ServerLifecycleManaging {
  private let registry: ServerRegistry
  private let connections: any ConnectionStoring
  private let builder: ClientBuilder
  private let versionDetector: any PiholeVersionDetecting
  private let allowsServerChanges: Bool
  private let maxServers: Int
  private let persistentChangeHandler: () -> Void
  private let logger = Logger(subsystem: Logger.appSubsystem, category: "server-lifecycle")
  private var reservedSlots = 0
  private var started = false
  /// Set by `closeAll()`. Shutdown is final: no mutator may attach or build a handle.
  private var isClosing = false
  /// The single drain started by the first `closeAll()`. Overlapping callers await it.
  private var closeAllTask: Task<Void, Never>?

  public init(
    registry: ServerRegistry,
    connections: any ConnectionStoring,
    builder: ClientBuilder,
    versionDetector: any PiholeVersionDetecting,
    allowsServerChanges: Bool,
    maxServers: Int = 2,
    persistentChangeHandler: @escaping () -> Void = {}
  ) {
    self.registry = registry
    self.connections = connections
    self.builder = builder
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
      if let handle = try? builder.buildService(config: config, credential: credential) {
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
    let service = try builder.buildService(config: config, credential: credential)

    do {
      _ = try await service.checkStatus()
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

  /// Validates a new credential against the server without persisting anything.
  /// checkStatus() probes both versions: v6 logs in lazily on that request
  /// (throws .totpRequired / .invalidCredentials) and v5 checks the token
  /// (throws .unauthorized for a wrong or missing token).  The probe service
  /// is always closed — including when the probe fails mid-way — so no
  /// server-side session leaks accumulate (v6 has a session limit).
  ///
  /// - Returns: true when the server reports no password is set (v6 signal:
  ///   HTTP 200 with a null SID, even if a credential was supplied).
  public func verifyCredential(id: UUID, credential: String) async throws -> Bool {
    guard let config = registry.servers.first(where: { $0.id == id }) else {
      throw PiholeError.unknown("Server not found")
    }
    guard ServerConfig.validatedURL(config.url) != nil else {
      throw PiholeError.invalidServerURL
    }
    let probe = try builder.buildClient(config: config, credential: credential)
    do {
      _ = try await probe.checkStatus()
    } catch {
      await probe.close()
      throw error
    }
    await probe.close()
    return await probe.isPasswordless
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
  /// same drain.
  public func closeAll() async {
    isClosing = true
    if closeAllTask == nil {
      closeAllTask = Task { [registry] in
        await withTaskGroup(of: Void.self) { group in
          for handle in registry.removeAllHandles() { group.addTask { await handle.close() } }
        }
      }
    }
    await closeAllTask?.value
  }

  // MARK: - Helpers

  private func updateExistingHandle(
    _ handle: any PiholeServiceProviding,
    current: ServerConfig,
    updated config: ServerConfig,
    credential: String?
  ) -> Bool {
    var updated = config
    let needsNewClient = updated.url != current.url || credential != nil
    var newClient: (any PiholeAPIProviding)?
    if needsNewClient {
      let newCredential: String
      if let credential {
        newCredential = credential
      } else {
        do {
          // A keychain read failure must fail the edit: building an
          // unauthenticated client would silently drop the stored credential.
          newCredential = try connections.readCredential(for: updated.id) ?? ""
        } catch {
          logger.error("Credential read failed: \(error.localizedDescription, privacy: .public)")
          return false
        }
      }
      guard let client = makeReplacementClient(id: updated.id, config: updated, credential: newCredential) else {
        return false
      }
      newClient = client
    }

    if let credential, !persistCredentialChange(credential, for: updated.id) {
      if let newClient {
        Task { await newClient.close() }
      }
      return false
    }

    if credential != nil {
      updated.connectionRevision = UUID()
    }
    registry.update(updated)
    handle.label = updated.label
    handle.url = updated.url
    handle.version = updated.version
    if let newClient {
      handle.replaceConnection(with: newClient)
    }
    return true
  }

  private func attachNewHandle(
    config: ServerConfig,
    credential: String?
  ) -> Bool {
    var updated = config
    let newCredential: String
    if let credential {
      newCredential = credential
    } else {
      do {
        // A keychain read failure must fail the edit: attaching a handle with
        // an empty credential would silently drop the stored one.
        newCredential = try connections.readCredential(for: updated.id) ?? ""
      } catch {
        logger.error("Credential read failed: \(error.localizedDescription, privacy: .public)")
        return false
      }
    }
    guard let newHandle = makeReplacementService(id: updated.id, config: updated, credential: newCredential) else {
      return false
    }

    if let credential, !persistCredentialChange(credential, for: updated.id) {
      Task { await newHandle.close() }
      return false
    }

    if credential != nil {
      updated.connectionRevision = UUID()
    }
    registry.update(updated)
    registry.attachHandle(newHandle, for: updated.id)
    return true
  }

  /// Saves or clears the credential; returns false on failure.
  private func persistCredentialChange(_ credential: String, for id: UUID) -> Bool {
    do {
      if credential.isEmpty {
        try connections.deleteCredential(for: id)
      } else {
        try connections.saveCredential(credential, for: id)
      }
      return true
    } catch {
      return false
    }
  }

  private func makeReplacementClient(
    id: UUID,
    config: ServerConfig,
    credential: String
  ) -> (any PiholeAPIProviding)? {
    do {
      return try builder.buildClient(config: config, credential: credential)
    } catch {
      logReconnectFailure(id: id, error: error)
      return nil
    }
  }

  private func makeReplacementService(
    id: UUID,
    config: ServerConfig,
    credential: String
  ) -> (any PiholeServiceProviding)? {
    do {
      return try builder.buildService(config: config, credential: credential)
    } catch {
      logReconnectFailure(id: id, error: error)
      return nil
    }
  }

  private func logReconnectFailure(id: UUID, error: any Error) {
    logger.error(
      "Reconnect failed for \(id.uuidString, privacy: .public): \(error.localizedDescription, privacy: .public)")
  }

  private func detectVersion(url urlString: String) async throws -> ServerVersion {
    guard let url = ServerConfig.validatedURL(urlString) else {
      throw PiholeError.invalidServerURL
    }

    let session = builder.makeDetectionSession(for: urlString)
    defer { session.invalidateAndCancel() }

    return try await versionDetector.detect(baseURL: url, session: session)
  }

  private func saveServers() {
    connections.saveServers(registry.servers)
  }
}

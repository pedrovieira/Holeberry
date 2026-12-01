import Combine
import Foundation
import OSLog

// swiftlint:disable file_length type_body_length

@MainActor
public final class PiholeServerManager: PiholeServerManaging, ObservableObject {
  private static let maxServers = 2
  @Published public var servers: [ServerConfig] = []
  public var serversPublisher: Published<[ServerConfig]>.Publisher { $servers }
  private let storage: any AppStorageProviding
  private let serviceFactory: any PiholeServiceFactory
  private let versionDetector: any PiholeVersionDetecting
  private let urlSessionFactory: any URLSessionFactory
  private let executionMode: ServiceExecutionMode
  private let allowsServerChanges: Bool
  private let logger = Logger(subsystem: Logger.appSubsystem, category: "server-manager")
  /// Called after a persisted server or credential change.
  private let persistentChangeHandler: () -> Void
  private var services: [UUID: any PiholeServiceProviding] = [:]
  private struct UnblockKey: Hashable {
    let serverID: UUID
    let domain: String
  }
  private var inProgressUnblocks: Set<UnblockKey> = []

  public init(
    storage: any AppStorageProviding,
    serviceFactory: any PiholeServiceFactory,
    versionDetector: any PiholeVersionDetecting,
    urlSessionFactory: any URLSessionFactory,
    executionMode: ServiceExecutionMode = .application,
    allowsServerChanges: Bool = true,
    persistentChangeHandler: @escaping () -> Void = {}
  ) {
    self.storage = storage
    self.serviceFactory = serviceFactory
    self.versionDetector = versionDetector
    self.urlSessionFactory = urlSessionFactory
    self.executionMode = executionMode
    self.allowsServerChanges = allowsServerChanges
    self.persistentChangeHandler = persistentChangeHandler
    self.servers = []
    loadServers()
  }

  // MARK: - Server Lookup

  /// Returns the saved label or hostname for a known server, or nil for an unknown ID.
  /// Empty and whitespace-only labels fall back to the hostname, or the URL if no nonempty host is available.
  public func displayLabel(for id: UUID) -> String? {
    guard let server = servers.first(where: { $0.id == id }) else { return nil }
    return server.displayName
  }

  // MARK: - Server CRUD

  public func addServer(label: String?, icon: String? = nil, url: String, credential: String) async throws {
    guard allowsServerChanges else {
      throw HoleberryError.storageUnavailable
    }

    guard servers.count < Self.maxServers else {
      throw HoleberryError.maxServersReached(max: Self.maxServers)
    }

    guard let serverURL = URL(string: url) else {
      throw PiholeError.unknown("Invalid URL format")
    }

    let version = try await detectVersion(url: url)

    let config = ServerConfig(
      label: label,
      icon: icon,
      url: url,
      version: version
    )
    let session = makeSession(trusting: serverURL)
    let service = try buildService(config: config, credential: credential, session: session)

    do {
      _ = try await service.checkStatus()

      if await service.isPasswordless || credential.isEmpty {
        try? storage.deleteCredential(for: config.id)
      } else {
        try storage.saveCredential(credential, for: config.id)
      }
    } catch {
      // The service owns its transport; close discards it, so a failed add
      // leaves no session behind.
      await service.close()
      throw error
    }

    servers.append(config)
    services[config.id] = service
    saveServers()

    logger.info("Added server: \(config.label ?? config.url, privacy: .public)")
    persistentChangeHandler()
  }

  /// Returns false without changing the connection if credential persistence fails or edits are unavailable.
  @discardableResult
  public func updateServer(
    id: UUID,
    label: String?,
    icon: String? = nil,
    url: String,
    credential: String?,
    version: ServerVersion? = nil
  ) -> Bool {
    guard allowsServerChanges, let idx = servers.firstIndex(where: { $0.id == id }) else { return false }

    if let credential, !persistCredentialChange(credential, for: id) {
      return false
    }

    // nil keeps the credential; "" clears it. Explicit values always trigger an edit.
    // Avoid keychain reads and Unicode-normalized string comparisons.
    if let existingService = services[id] {
      let urlChanged = url != existingService.url

      if let label { existingService.label = label }
      servers[idx].icon = icon
      existingService.url = url
      if let version { existingService.version = version }

      if urlChanged || credential != nil {
        reconnectExistingService(existingService, id: id, url: url, credential: credential)
      }
    } else {
      if let label { servers[idx].label = label }
      servers[idx].icon = icon
      servers[idx].url = url
      if let version { servers[idx].version = version }
    }

    if credential != nil {
      // Invalidate fetches started before this credential write.
      servers[idx].connectionRevision = UUID()
    }

    syncConfigs()
    saveServers()
    logger.info("Updated server: \(label ?? url, privacy: .public)")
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
    guard let config = servers.first(where: { $0.id == id }) else {
      throw PiholeError.unknown("Server not found")
    }
    guard let serverURL = URL(string: config.url) else {
      throw PiholeError.unknown("Invalid URL format")
    }
    let session = makeSession(trusting: serverURL)
    let probe = try buildClient(config: config, credential: credential, session: session)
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
    guard allowsServerChanges else { return false }
    do {
      try storage.removeServer(id: id)
    } catch {
      logger.error("Server removal failed: \(error.localizedDescription, privacy: .public)")
      return false
    }
    let hadServer = servers.contains { $0.id == id }
    servers.removeAll { $0.id == id }
    if let service = services.removeValue(forKey: id) {
      Task { await service.close() }
    }
    logger.info("Deleted server: \(id.uuidString, privacy: .public)")
    if hadServer {
      persistentChangeHandler()
    }
    return true
  }

  // MARK: - Helpers

  /// Saves or clears the credential; returns false on failure.
  private func persistCredentialChange(_ credential: String, for id: UUID) -> Bool {
    do {
      if credential.isEmpty {
        try storage.deleteCredential(for: id)
      } else {
        try storage.saveCredential(credential, for: id)
      }
      return true
    } catch {
      return false
    }
  }

  private func reconnectExistingService(
    _ existingService: any PiholeServiceProviding,
    id: UUID,
    url: String,
    credential: String?
  ) {
    let currentCredential = credential ?? (try? storage.readCredential(for: id)) ?? ""
    let config = ServerConfig(
      id: id,
      label: existingService.label,
      url: url,
      version: existingService.version
    )
    guard let serverURL = URL(string: url) else { return }
    let session = makeSession(trusting: serverURL)
    do {
      let client = try serviceFactory.buildClient(
        config: config, credential: currentCredential, session: session)
      existingService.replaceConnection(with: client)
    } catch {
      session.invalidateAndCancel()
      logger.error(
        "Reconnect failed for \(id.uuidString, privacy: .public): \(error.localizedDescription, privacy: .public)")
    }
  }

  /// Builds a service for `config`, discarding `session` when construction fails.
  ///
  /// The transport is owned by whoever holds it: the returned service releases
  /// it on `close()` (for v6, through its session actor). No one else keeps the
  /// session, so a failed build must tear it down here or the orphaned session
  /// outlives the attempt.
  private func buildService(
    config: ServerConfig,
    credential: String,
    session: any HTTPRequestable
  ) throws -> any PiholeServiceProviding {
    do {
      return try serviceFactory.buildService(
        config: config,
        credential: credential,
        session: session,
        storage: storage,
        executionMode: executionMode
      )
    } catch {
      session.invalidateAndCancel()
      throw error
    }
  }

  /// Builds a bare client for `config`, discarding `session` when construction fails.
  private func buildClient(
    config: ServerConfig,
    credential: String,
    session: any HTTPRequestable
  ) throws -> any PiholeAPIProviding {
    do {
      return try serviceFactory.buildClient(config: config, credential: credential, session: session)
    } catch {
      session.invalidateAndCancel()
      throw error
    }
  }

  private func makeSession(trusting url: URL) -> any HTTPRequestable {
    let hosts = Set(servers.compactMap { URL(string: $0.url)?.host } + [url.host].compactMap { $0 })
    return urlSessionFactory.makeSession(configuration: .ephemeral, trustedHosts: hosts)
  }

  private func detectVersion(url urlString: String) async throws -> ServerVersion {
    guard let url = URL(string: urlString) else {
      throw PiholeError.unknown("Invalid URL format")
    }

    let session = makeSession(trusting: url)
    defer { session.invalidateAndCancel() }

    return try await versionDetector.detect(baseURL: url, session: session)
  }

  // MARK: - Status & Blocking

  /// Returns blocking status for the selected servers. Each entry carries the typed
  /// error when that server's check failed (after its own retries).
  public func getBlockingStatus(scope: ServerScope) async -> [UUID: Result<BlockingStatus, PiholeError>] {
    await performOnServers(scope: scope) { try await $0.checkStatus() }
  }

  /// Snapshots targets before awaiting, preserving failures for missing selected servers.
  /// A no-target scope has no targets, so it starts no work and returns no result.
  private func performOnServers<Value: Sendable>(
    scope: ServerScope,
    operation: @escaping @MainActor @Sendable (any PiholeServiceProviding) async throws -> Value
  ) async -> [UUID: Result<Value, PiholeError>] {
    let configuredIDs = Set(servers.map(\.id))
    let ids: [UUID]
    switch scope {
    case .all: ids = servers.map(\.id)
    case .server(let id): ids = [id]
    case .noTarget: ids = []
    }
    let clients = services
    return await withTaskGroup(of: (UUID, Result<Value, PiholeError>).self) { group in
      for id in ids {
        let client = configuredIDs.contains(id) ? clients[id] : nil
        group.addTask {
          guard let client else { return (id, .failure(.unknown("Server not found"))) }
          do {
            return (id, .success(try await operation(client)))
          } catch {
            return (id, .failure(error as? PiholeError ?? .unknown(error.localizedDescription)))
          }
        }
      }
      var results: [UUID: Result<Value, PiholeError>] = [:]
      for await (id, result) in group {
        results[id] = result
      }
      return results
    }
  }

  /// Single-server health check. Returns nil for an unknown server id.
  public func checkServer(id: UUID) async -> Result<BlockingStatus, PiholeError>? {
    guard let svc = services[id] else { return nil }
    do {
      let status = try await svc.checkStatus()
      return .success(status)
    } catch {
      let piholeError = error as? PiholeError ?? PiholeError.unknown(error.localizedDescription)
      if isCredentialFailure(piholeError) && !hasStoredCredential(id: id) {
        // No saved credential (never stored, or the keychain is unreadable):
        // surface "re-authenticate" instead of "password may have changed".
        return .failure(.missingCredential)
      }
      return .failure(piholeError)
    }
  }

  /// Whether the error means "the credential we tried was rejected" (as
  /// opposed to TOTP, rate limiting, or network problems).
  private func isCredentialFailure(_ error: PiholeError) -> Bool {
    switch error {
    case .invalidCredentials, .unauthorized:
      return true
    case .server(let code, _) where code == 401:
      return true
    default:
      return false
    }
  }

  public func hasStoredCredential(id: UUID) -> Bool {
    (try? storage.readCredential(for: id)) != nil
  }

  /// Toggle blocking on all servers. Returns per-server success/failure.
  public func setBlocking(enabled: Bool, duration: TimeInterval?) async -> [UUID: Bool] {
    let configs = servers
    let svcs = services
    return await withTaskGroup(of: (UUID, Bool).self) { group in
      for config in configs {
        let svc = svcs[config.id]
        let id = config.id
        group.addTask {
          do {
            guard let svc else { return (id, false) }
            try await withRetry(.destructive) {
              try await svc.setBlocking(enabled: enabled, duration: duration)
            }
            return (id, true)
          } catch {
            return (id, false)
          }
        }
      }
      var results: [UUID: Bool] = [:]
      for await (id, success) in group {
        results[id] = success
      }
      return results
    }
  }

  public func updateServerVersion(id: UUID, version: ServerVersion) {
    guard allowsServerChanges else { return }
    services[id]?.version = version
    syncConfigs()
    saveServers()
    persistentChangeHandler()
  }

  // MARK: - Session Management

  public func closeAll() async {
    await withTaskGroup(of: Void.self) { group in
      for (_, service) in services {
        group.addTask {
          await service.close()
        }
      }
    }
    services.removeAll()
    syncConfigs()
  }

  public func reloadServers() {
    loadServers()
  }

  // MARK: - Typed Operations

  /// Fans out one history read to the currently configured servers for each candidate.
  public func getDomainQueryHistory(
    domains: [String], forClientIP: String, interval: DateInterval
  ) async -> [String: [UUID: Result<DomainQueryHistory, PiholeError>]] {
    let serverIDs = Set(servers.map(\.id))
    return await withTaskGroup(of: (String, UUID, Result<DomainQueryHistory, PiholeError>).self) { group in
      for domain in Set(domains) {
        for id in serverIDs {
          group.addTask {
            do {
              let history = try await self.readDomainQueryHistory(
                domain: domain, clientIP: forClientIP, interval: interval, serverID: id)
              return (domain, id, .success(history))
            } catch {
              return (domain, id, .failure(error as? PiholeError ?? .unknown(error.localizedDescription)))
            }
          }
        }
      }
      var results: [String: [UUID: Result<DomainQueryHistory, PiholeError>]] = [:]
      for domain in Set(domains) { results[domain] = [:] }
      for await (domain, id, result) in group {
        results[domain, default: [:]][id] = result
      }
      return results
    }
  }

  private func readDomainQueryHistory(
    domain: String, clientIP: String, interval: DateInterval, serverID: UUID
  ) async throws -> DomainQueryHistory {
    try Task.checkCancellation()
    guard servers.contains(where: { $0.id == serverID }), let service = services[serverID] else {
      throw PiholeError.unknown("Server not found")
    }
    return try await service.getDomainQueryHistory(domain: domain, forClientIP: clientIP, interval: interval)
  }

  /// Fans out one managed mutation to the currently configured servers.
  public func applyDomainUnblock(
    domain: String, duration: TimeInterval?
  ) async -> [UUID: Result<DomainUnblockOutcome, PiholeError>] {
    let serverIDs = Set(servers.map(\.id))
    return await withTaskGroup(of: (UUID, Result<DomainUnblockOutcome, PiholeError>).self) { group in
      for id in serverIDs {
        group.addTask {
          do {
            let outcome = try await self.unblockOnServer(domain, duration: duration, serverID: id)
            return (id, .success(outcome))
          } catch {
            return (id, .failure(error as? PiholeError ?? .unknown(error.localizedDescription)))
          }
        }
      }
      var results: [UUID: Result<DomainUnblockOutcome, PiholeError>] = [:]
      for await (id, result) in group { results[id] = result }
      return results
    }
  }

  private func unblockOnServer(
    _ domain: String, duration: TimeInterval?, serverID: UUID
  ) async throws -> DomainUnblockOutcome {
    try Task.checkCancellation()
    let identity = try PiholeDomain.validatedIdentity(domain)
    guard servers.contains(where: { $0.id == serverID }), let service = services[serverID] else {
      throw PiholeError.unknown("Server not found")
    }
    let key = UnblockKey(serverID: serverID, domain: identity)
    // Hold the exact hostname across awaits. Its www variant has independent ownership and timers.
    guard inProgressUnblocks.insert(key).inserted else { return .inProgress }
    defer { inProgressUnblocks.remove(key) }
    return try await service.unblockDomain(identity, duration: duration)
  }

  public func getRecentBlocked(forClientIp: String?, interval: DateInterval) async throws -> [BlockedDomain] {
    let serverList = servers
    let svcs = services
    let log = logger
    let allBlocked: [BlockedDomain] = await withTaskGroup(
      of: [BlockedDomain].self
    ) { group in
      for config in serverList {
        guard let service = svcs[config.id] else { continue }
        let label = config.label ?? config.url
        group.addTask {
          do {
            return try await service.getRecentBlocked(forClientIp: forClientIp, interval: interval)
          } catch {
            log.warning(
              "getRecentBlocked failed on \(label): \(error.localizedDescription, privacy: .public)")
            return []
          }
        }
      }

      var allBlocked: [BlockedDomain] = []
      for await result in group {
        allBlocked.append(contentsOf: result)
      }
      return allBlocked
    }
    // Deduplicate by domain keeping the most recent timestamp, count occurrences
    let deduped: [BlockedDomain] = Dictionary(grouping: allBlocked, by: \.domain)
      .mapValues { entries in
        let mostRecent = entries.max { $0.timestamp < $1.timestamp } ?? entries[0]
        return BlockedDomain(
          domain: mostRecent.domain,
          timestamp: mostRecent.timestamp,
          count: entries.count,
          fromClientIp: mostRecent.fromClientIp)
      }
      .values
      .sorted { $0.timestamp > $1.timestamp }
    return deduped
  }

  /// Returns independent summary results for the selected servers.
  public func getQuerySummary(scope: ServerScope) async -> [UUID: Result<QuerySummary, PiholeError>] {
    await performOnServers(scope: scope) { try await $0.getQuerySummary() }
  }

  /// Triggers a gravity update on all servers; unsupported ones are skipped.
  public func updateGravity() async -> [UUID: Result<Void, PiholeError>] {
    let svcs = services
    return await withTaskGroup(of: (UUID, Result<Void, PiholeError>).self) { group in
      for config in servers {
        let svc = svcs[config.id]
        let id = config.id
        group.addTask {
          guard let svc else { return (id, .failure(PiholeError.unknown("Server not found"))) }
          do {
            try await svc.updateGravity()
            return (id, .success(()))
          } catch {
            let piholeError = error as? PiholeError ?? PiholeError.unknown(error.localizedDescription)
            return (id, .failure(piholeError))
          }
        }
      }
      var results: [UUID: Result<Void, PiholeError>] = [:]
      for await (id, result) in group {
        // Skip servers whose API reports gravity updates as unsupported.
        if case .failure(PiholeError.unsupported) = result {
          continue
        }
        results[id] = result
      }
      return results
    }
  }

  // MARK: - Multi-server workflows

  public func unblock(domain: String, duration: TimeInterval) async throws -> [UUID: DomainUnblockOutcome] {
    guard !servers.isEmpty else { throw PiholeError.unknown("No configured Pi-hole instance") }

    let results = await applyDomainUnblock(
      domain: domain, duration: duration)
    try Task.checkCancellation()
    let outcomes = results.compactMapValues { try? $0.get() }
    guard !outcomes.isEmpty else {
      let lastError = results.values.compactMap {
        if case .failure(let error) = $0 { return error }
        return nil
      }.last
      throw lastError ?? PiholeError.unknown("Failed to unblock on all servers")
    }
    return outcomes
  }

  public func addToAllowlist(domain: String) async -> [UUID: DomainUnblockOutcome] {
    let results = await applyDomainUnblock(
      domain: domain, duration: nil)
    for (configId, result) in results {
      if case .failure(let error) = result {
        let label = servers.first { $0.id == configId }?.label ?? configId.uuidString
        self.logger.warning(
          "Allowlist failed on \(label): \(error.localizedDescription, privacy: .public)"
        )
      }
    }
    return results.compactMapValues { try? $0.get() }
  }

  // MARK: - Persistence

  private func loadServers() {
    let configs: [ServerConfig] = storage.loadServers()
    logger.debug("loadServers: found \(configs.count) configs")

    if configs.isEmpty {
      logger.debug("loadServers: Defaults returned empty — no persisted servers")
    }

    servers = configs

    for config in servers {
      // Build the service even without a stored credential (using an empty
      // one): the health check then fails as an auth error and the UI can
      // offer a "Re-authenticate" affordance instead of "unreachable".
      let credential = (try? storage.readCredential(for: config.id)) ?? ""
      guard let serverURL = URL(string: config.url) else { continue }
      let session = makeSession(trusting: serverURL)
      if let rebuilt = try? buildService(config: config, credential: credential, session: session) {
        services[config.id] = rebuilt
      }
    }

    syncConfigs()
  }

  private func saveServers() {
    storage.saveServers(servers)
  }

  private func syncConfigs() {
    servers = servers.map { config in
      if let svc = services[config.id] {
        return ServerConfig(
          id: svc.id,
          label: svc.label,
          icon: config.icon,
          url: svc.url,
          version: svc.version,
          connectionRevision: config.connectionRevision
        )
      }
      return config
    }
  }
}

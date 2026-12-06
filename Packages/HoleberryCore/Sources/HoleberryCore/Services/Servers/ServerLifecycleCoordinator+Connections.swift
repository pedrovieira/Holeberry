import Foundation
import OSLog

/// Connection building, credential persistence, and verification helpers for `ServerLifecycleCoordinator`.
extension ServerLifecycleCoordinator {
  /// Validates a new credential against the server without persisting anything.
  /// verifyCredential() probes both versions: v6 logs in lazily on that request
  /// (throws .totpRequired / .invalidCredentials) and v5 checks the token
  /// (throws .unauthorized for a wrong or missing token).  The probe service
  /// is always closed — including when the probe fails mid-way — so no
  /// server-side session leaks accumulate (v6 has a session limit).
  ///
  /// - Returns: true when the server reports no password is set (v6 signal:
  ///   HTTP 200 with a null SID, even if a credential was supplied).
  public func verifyCredential(id: UUID, credential: String) async throws -> Bool {
    guard let config = registry.servers.first(where: { $0.id == id }) else {
      throw ServerError.unknown("Server not found")
    }
    guard ServerConfig.validatedURL(config.url) != nil else {
      throw ServerError.invalidServerURL
    }
    let probe = try builder.buildClient(using: clientFactory, config: config, credential: credential)
    let isPasswordless: Bool
    do {
      isPasswordless = try await probe.verifyCredential()
    } catch {
      await probe.close()
      throw error
    }
    await probe.close()
    return isPasswordless
  }

  // MARK: - Helpers

  func updateExistingHandle(
    _ handle: ServerHandle,
    current: ServerConfig,
    updated config: ServerConfig,
    credential: String?
  ) -> Bool {
    var updated = config
    let needsNewClient = !updated.hasSameConnection(as: current) || credential != nil
    var newClient: (any DNSControlClient)?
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
    if let newClient {
      // Known risk (out of scope): records survive a URL swap, so expiry or revert may hit a
      // different Pi-hole; v5 has no ownership token and can delete a hand-added entry.
      handle.connection.replaceConnection(with: newClient)
    }
    return true
  }

  func attachNewHandle(
    config: ServerConfig,
    credential: String?
  ) -> Bool {
    var updated = config
    let newCredential: String
    var previousCredential: String?
    if let credential {
      newCredential = credential
      do {
        // Capture the old credential first: a successful save followed by a
        // failed build is rolled back to this value.
        previousCredential = try connections.readCredential(for: updated.id)
      } catch {
        logger.error("Credential read failed: \(error.localizedDescription, privacy: .public)")
        return false
      }
      // Persist before building: the coordinator's `start()` rewrites the stored
      // temporary unblocks, so a discarded build must not outlive a failed save.
      guard persistCredentialChange(credential, for: updated.id) else {
        return false
      }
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
    guard let newHandle = makeReplacementHandle(id: updated.id, config: updated, credential: newCredential) else {
      if credential != nil {
        restoreCredential(previousCredential, for: updated.id)
      }
      return false
    }

    if credential != nil {
      updated.connectionRevision = UUID()
    }
    registry.update(updated)
    registry.attachHandle(newHandle, for: updated.id)
    newHandle.unblocks.start()
    return true
  }

  /// Restores the credential stored before a successful save whose replacement
  /// build then failed. Best effort: the save already succeeded, so a restore
  /// failure leaves the new credential in place.
  func restoreCredential(_ credential: String?, for id: UUID) {
    do {
      if let credential {
        try connections.saveCredential(credential, for: id)
      } else {
        try connections.deleteCredential(for: id)
      }
    } catch {
      logger.error("Credential restore failed: \(error.localizedDescription, privacy: .public)")
    }
  }

  /// Saves or clears the credential; returns false on failure.
  func persistCredentialChange(_ credential: String, for id: UUID) -> Bool {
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

  func makeReplacementClient(
    id: UUID,
    config: ServerConfig,
    credential: String
  ) -> (any DNSControlClient)? {
    do {
      return try builder.buildClient(using: clientFactory, config: config, credential: credential)
    } catch {
      logReconnectFailure(id: id, error: error)
      return nil
    }
  }

  func makeReplacementHandle(
    id: UUID,
    config: ServerConfig,
    credential: String
  ) -> ServerHandle? {
    do {
      let client = try builder.buildClient(using: clientFactory, config: config, credential: credential)
      let connection = ServerConnection(client: client)
      return ServerHandle(
        connection: connection,
        unblocks: makeUnblockCoordinator(
          serverID: id,
          version: config.version,
          connection: connection)
      )
    } catch {
      logReconnectFailure(id: id, error: error)
      return nil
    }
  }

  func logReconnectFailure(id: UUID, error: any Error) {
    logger.error(
      "Reconnect failed for \(id.uuidString, privacy: .public): \(error.localizedDescription, privacy: .public)")
  }

  func detectVersion(url urlString: String, pin: String?) async throws -> ServerVersion {
    guard let url = ServerConfig.validatedURL(urlString) else {
      throw ServerError.invalidServerURL
    }

    let session = builder.makeDetectionSession(for: urlString, pin: pin)
    defer { session.invalidateAndCancel() }

    return try await versionDetector.detect(baseURL: url, session: session)
  }

  func saveServers() {
    connections.saveServers(registry.servers)
  }

  // MARK: - Certificate trust

  /// Starts the certificate-trust backfill unless it is already running.
  ///
  /// The loop probes every saved HTTPS server without a trust decision on the
  /// first tick, then once every `trustProbeInterval` seconds. It stops itself
  /// once every HTTPS server has a decision. A no-op in recovery mode, during
  /// shutdown, or when there is nothing to probe.
  public func startTrustBackfill() {
    start()
    guard canRunTrustBackfill, !trustScheduler.isRunning else { return }
    startTrustScheduler()
  }

  /// Restarts the backfill so a URL-edited server is probed on the first tick
  /// instead of waiting out the current interval. Internal because the edit
  /// path lives in another file.
  func restartTrustBackfill() {
    start()
    guard canRunTrustBackfill else { return }
    if trustScheduler.isRunning {
      trustScheduler.stop()
    }
    startTrustScheduler()
  }

  private var canRunTrustBackfill: Bool {
    !isShuttingDown && allowsServerChanges && hasUndecidedHTTPSServers
  }

  private func startTrustScheduler() {
    trustScheduler.start(interval: trustProbeInterval) { [weak self] in
      await self?.probeUndecidedServers()
    }
  }

  /// One backfill pass: probes each undecided HTTPS server in sequence. A
  /// failed probe is logged and retried on the next tick. The scheduler runs
  /// the tick to completion before sleeping, so passes never overlap; a
  /// cancelled pass exits without saving.
  private func probeUndecidedServers() async {
    guard !isShuttingDown, allowsServerChanges else { return }

    for config in registry.servers {
      guard !isShuttingDown, !Task.isCancelled else { return }
      guard config.trust == nil,
        let url = ServerConfig.validatedURL(config.url),
        url.scheme?.lowercased() == "https"
      else {
        continue
      }
      let generation = trustGeneration(for: config.id)
      let trust: ServerTrust?
      do {
        trust = try await certificateTrust(for: url)
      } catch {
        logger.debug("Certificate probe skipped for \(config.id.uuidString, privacy: .public)")
        guard !Task.isCancelled else { return }
        continue
      }
      guard !Task.isCancelled else { return }
      guard let trust else { continue }
      persistTrust(
        trust,
        for: config.id,
        expectedURL: config.url,
        generation: generation
      )
    }

    if !hasUndecidedHTTPSServers {
      trustScheduler.stop()
    }
  }

  /// True while at least one saved HTTPS server still needs a trust decision.
  private var hasUndecidedHTTPSServers: Bool {
    registry.servers.contains { config in
      guard config.trust == nil, let url = ServerConfig.validatedURL(config.url) else {
        return false
      }
      return url.scheme?.lowercased() == "https"
    }
  }

  /// Probes only HTTPS servers; plain HTTP has no TLS layer to trust. A nil
  /// probe result means the system trusts the certificate; a fingerprint means
  /// the system rejected it and the leaf must be pinned.
  func certificateTrust(for url: URL) async throws -> ServerTrust? {
    guard url.scheme?.lowercased() == "https" else { return nil }
    guard let pin = try await certificateProbe.untrustedCertificateSHA256(for: url) else {
      return .system
    }
    return .pinned(sha256: pin)
  }

  /// Stores a probed trust decision through the normal write path so the client
  /// is rebuilt. Only fills an empty decision: a late probe never replaces one
  /// saved after it started, and a probe superseded by a URL edit never writes.
  /// Returns false when the server changed, disappeared, or already has a
  /// decision.
  @discardableResult
  func persistTrust(_ trust: ServerTrust, for id: UUID, expectedURL: String, generation: Int) -> Bool {
    guard !isShuttingDown,
      let current = registry.servers.first(where: { $0.id == id }),
      current.url == expectedURL,
      current.trust == nil,
      trustGeneration(for: id) == generation
    else {
      return false
    }

    var updated = current
    updated.trust = trust
    let saved: Bool
    if let handle = registry.handle(for: id) {
      saved = updateExistingHandle(handle, current: current, updated: updated, credential: nil)
    } else {
      saved = attachNewHandle(config: updated, credential: nil)
    }
    if saved {
      saveServers()
      persistentChangeHandler()
    }
    return saved
  }

  /// Overwrites the saved TLS trust decision for a server.
  ///
  /// This is the only API that replaces an existing decision; callers must have
  /// the user's confirmation for `trust`. Returns false without changing
  /// anything when the server changed, disappeared, is not HTTPS, or edits are
  /// unavailable.
  @discardableResult
  public func replaceTrust(_ trust: ServerTrust, for id: UUID, expectedURL: String) -> Bool {
    start()
    guard !isShuttingDown,
      allowsServerChanges,
      let current = registry.servers.first(where: { $0.id == id }),
      current.url == expectedURL,
      let url = ServerConfig.validatedURL(current.url),
      url.scheme?.lowercased() == "https"
    else {
      return false
    }

    if trust == current.trust {
      return true
    }

    // Bump first so a backfill probe already in flight cannot write after this.
    bumpTrustGeneration(for: id)
    var updated = current
    updated.trust = trust
    let saved: Bool
    if let handle = registry.handle(for: id) {
      saved = updateExistingHandle(handle, current: current, updated: updated, credential: nil)
    } else {
      saved = attachNewHandle(config: updated, credential: nil)
    }
    if saved {
      saveServers()
      persistentChangeHandler()
    }
    return saved
  }
}

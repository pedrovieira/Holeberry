import Foundation

/// Certificate-trust decisions for adding and editing a server.
///
/// The probe never saves. The UI asks the user, then passes the confirmed
/// decision to `addServer` or `updateServer`; only `replaceTrust` overwrites a
/// decision that is already saved.
extension ServerLifecycleCoordinator {
  /// Probes the certificate at `url` without saving anything.
  ///
  /// A plain-HTTP URL returns nil and is not probed.
  public func checkCertificate(url: String) async throws -> ServerTrust? {
    let normalizedURL = ServerConfig.normalizedURL(url)
    guard let validatedURL = ServerConfig.validatedURL(normalizedURL) else {
      throw ServerError.invalidServerURL
    }
    guard validatedURL.scheme?.lowercased() == "https" else { return nil }
    return try await certificateTrust(for: validatedURL)
  }

  /// Resolves the trust to store for a new server. A confirmed decision wins;
  /// otherwise only a system-trusted certificate is accepted, because an
  /// unconfirmed pin would be a silent decision the user never made.
  func resolveAddTrust(for url: URL, confirmed: ServerTrust?) async throws -> ServerTrust? {
    guard url.scheme?.lowercased() == "https" else { return nil }
    if let confirmed { return confirmed }
    switch try await certificateTrust(for: url) {
    case .some(.system):
      return .system
    case .some(.pinned), nil:
      throw ServerError.tlsUntrusted
    }
  }

  /// Resolves the trust to store for an edit. Only a changed HTTPS URL takes
  /// the confirmed decision; an unchanged URL keeps its saved one, and a
  /// plain-HTTP URL has none.
  func resolveUpdateTrust(
    current: ServerConfig,
    urlChanged: Bool,
    isHTTPS: Bool,
    confirmed: ServerTrust?
  ) -> ServerTrust? {
    guard isHTTPS else { return nil }
    return urlChanged ? confirmed : current.trust
  }

  /// A changed HTTPS URL needs the user's confirmed decision. Clearing the pin
  /// and waiting for a silent backfill probe would save a decision the user
  /// never made.
  func refusesUpdateTrust(urlChanged: Bool, isHTTPS: Bool, confirmed: ServerTrust?) -> Bool {
    urlChanged && isHTTPS && confirmed == nil
  }

  /// Starts the backfill after an edit. A changed HTTPS URL always carries a
  /// confirmed decision, so only an unchanged, undecided HTTPS server joins
  /// the loop.
  func updateTrustBackfill(urlChanged: Bool, isHTTPS: Bool, decided: Bool) {
    guard !urlChanged, !decided, isHTTPS else { return }
    startTrustBackfill()
  }

  func handleNetworkPathEvent(_ event: NetworkPathEvent) {
    switch event {
    case .lost:
      trustScheduler.stop()
    case .available:
      // Stop first: startTrustBackfill() does nothing while it runs, and a new network must be probed at once.
      trustScheduler.stop()
      startTrustBackfill()
    }
  }
}

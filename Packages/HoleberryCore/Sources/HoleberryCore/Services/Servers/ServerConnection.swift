import Foundation

/// One server's live client: leases it per operation, swaps it on edits, and
/// closes retired clients once their last call ends.
/// Internal: no public API may return a `ServerConnection` or the client it holds.
/// `DNSClientFactory` builds bare clients, but it is `package`.
/// No public API returns a client that can write
/// (see `DNSControlClient`).
@MainActor
final class ServerConnection {
  private var wrapped: any DNSControlClient

  /// Calls currently running on a client, keyed by object identity.
  private var inFlightCounts: [ObjectIdentifier: Int] = [:]
  /// Clients replaced while calls were still in flight. Each is closed when
  /// its last call finishes.
  private var retiringClients: [ObjectIdentifier: any DNSControlClient] = [:]
  /// Background closes already started for replaced clients.  `close()` awaits
  /// them so a retired client is fully closed before `close()` returns.
  private var pendingCloses: [UUID: Task<Void, Never>] = [:]
  /// Set by `close()`. Close is final; repeated calls are no-ops.
  private var isClosed = false

  init(client: any DNSControlClient) {
    self.wrapped = client
  }

  // MARK: - Connection

  /// Swaps the client for later calls; in-flight calls finish on the previous one,
  /// which is closed once they finish. Pass a newly built client, never a replaced one.
  func replaceConnection(with client: any DNSControlClient) {
    let previous = wrapped
    guard ObjectIdentifier(previous) != ObjectIdentifier(client) else { return }
    wrapped = client
    retiringClients.removeValue(forKey: ObjectIdentifier(client))
    let key = ObjectIdentifier(previous)
    if (inFlightCounts[key] ?? 0) == 0 {
      startClose(of: previous)
    } else {
      retiringClients[key] = previous
    }
  }

  /// Leases the current client for one operation. The call finishes on the
  /// client it started with, even if the connection is swapped mid-flight.
  func withClient<T>(
    _ body: (any DNSControlClient) async throws -> T
  ) async rethrows -> T {
    let client = wrapped
    let key = ObjectIdentifier(client)
    inFlightCounts[key, default: 0] += 1
    defer {
      let remaining = (inFlightCounts[key] ?? 1) - 1
      if remaining > 0 {
        inFlightCounts[key] = remaining
      } else {
        inFlightCounts.removeValue(forKey: key)
        if let retiring = retiringClients.removeValue(forKey: key) {
          startClose(of: retiring)
        }
      }
    }
    return try await body(client)
  }

  /// Starts a close for a replaced client and keeps the task for `close()`.
  /// The task removes itself when the close finishes.
  private func startClose(of client: any DNSControlClient) {
    let id = UUID()
    let task = Task { [weak self] in
      await client.close()
      self?.pendingCloses.removeValue(forKey: id)
    }
    pendingCloses[id] = task
  }

  // MARK: - Passthrough methods

  @discardableResult
  func verifyCredential() async throws -> Bool {
    try await withClient { try await $0.verifyCredential() }
  }

  func checkStatus() async throws -> BlockingStatus {
    try await withClient { try await $0.checkStatus() }
  }

  func getQuerySummary() async throws -> QuerySummary {
    try await withClient { try await $0.getQuerySummary() }
  }

  func refreshBlocklists() async throws {
    try await withClient { try await $0.refreshBlocklists() }
  }

  func setBlocking(enabled: Bool, duration: TimeInterval?) async throws {
    try await withClient { try await $0.setBlocking(enabled: enabled, duration: duration) }
  }

  func getRecentBlocked(forClientIp: String?, interval: DateInterval) async throws -> [BlockedDomain] {
    try await withClient { try await $0.getRecentBlocked(forClientIp: forClientIp, interval: interval) }
  }

  func getDeviceQueryCounts(limit: Int) async throws -> [DeviceQueryCount] {
    try await withClient { try await $0.getDeviceQueryCounts(limit: limit) }
  }

  func getDomainQueryHistory(
    domains: [String], forClientIP: String, interval: DateInterval
  ) async throws -> [String: DomainQueryHistory] {
    try await withClient {
      try await $0.getDomainQueryHistory(domains: domains, forClientIP: forClientIP, interval: interval)
    }
  }

  /// Ends every session, including clients replaced while calls were still in
  /// flight, and waits for closes already started for replaced clients.  An
  /// in-flight call on a retired client may fail after this.
  ///
  /// Close is final. Repeated calls are no-ops.
  func close() async {
    guard !isClosed else { return }
    isClosed = true

    let clients = [wrapped] + Array(retiringClients.values)
    retiringClients.removeAll()
    let closes = Array(pendingCloses.values)
    pendingCloses.removeAll()
    for client in clients {
      await client.close()
    }
    for close in closes {
      await close.value
    }
  }

  /// Test hook: number of background closes still tracked.
  var pendingCloseCount: Int { pendingCloses.count }
}

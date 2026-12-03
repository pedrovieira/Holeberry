import Foundation
import OSLog

// swiftlint:disable file_length

@MainActor
public final class TemporaryUnblockPiholeServiceDecorator: PiholeServiceProviding {
  private var wrapped: any PiholeAPIProviding

  /// Calls currently running on a client, keyed by object identity.
  private var inFlightCounts: [ObjectIdentifier: Int] = [:]
  /// Clients replaced while calls were still in flight. Each is closed when
  /// its last call finishes.
  private var retiringClients: [ObjectIdentifier: any PiholeAPIProviding] = [:]
  /// Background closes already started for replaced clients.  `close()` awaits
  /// them so a retired client is fully closed before the decorator returns.
  private var pendingCloses: [UUID: Task<Void, Never>] = [:]

  // Identity — delegates to wrapped
  public var id: UUID { wrapped.id }
  public var label: String? {
    get { wrapped.label }
    set { wrapped.label = newValue }
  }
  public var url: String {
    get { wrapped.url }
    set { wrapped.url = newValue }
  }
  public var version: ServerVersion {
    get { wrapped.version }
    set { wrapped.version = newValue }
  }
  public var isPasswordless: Bool {
    get async {
      await withClient { await $0.isPasswordless }
    }
  }

  // Unblock state — per-server
  private var activeRecords: [TempUnblockRecord] = []
  private var expiryTasks: [String: Task<Void, Never>] = [:]
  private var retryTasks: [String: Task<Void, Never>] = [:]
  private var reconcileTask: Task<Void, Never>?
  /// Set by `close()`. Background work stops for good; a user call that finishes
  /// later still saves its outcome for the next launch.
  private var isClosed = false
  // A present key holds the domain across network awaits, with FIFO waiters.
  private var domainWaiters: [String: [CheckedContinuation<Void, Never>]] = [:]
  private let backoffIntervals: [TimeInterval]
  private let storage: any TempUnblockStoring
  private let notificationCenter: NotificationCenter
  private let retrySleep: @Sendable (Duration) async throws -> Void
  private let sleep: (TimeInterval) async throws -> Void
  private let logger = Logger(subsystem: Logger.appSubsystem, category: "temp-unblock")

  public init(
    service: any PiholeAPIProviding,
    backoffIntervals: [TimeInterval] = [10, 30, 120, 600],
    storage: any TempUnblockStoring,
    notificationCenter: NotificationCenter = .default,
    retrySleep: @escaping @Sendable (Duration) async throws -> Void = {
      try await ContinuousClock().sleep(for: $0)
    },
    sleep: @escaping (TimeInterval) async throws -> Void = { try await sleepForSeconds($0) }
  ) {
    self.wrapped = service
    self.backoffIntervals = backoffIntervals
    self.storage = storage
    self.notificationCenter = notificationCenter
    self.retrySleep = retrySleep
    self.sleep = sleep
    self.activeRecords = restoreFromStorage()
    saveRecords()
    if !activeRecords.isEmpty {
      let records = activeRecords
      reconcileTask = Task { [weak self] in await self?.reconcileWithServer(records) }
    }
  }

  // MARK: - Connection

  /// Swaps the client for later calls; in-flight calls finish on the previous one,
  /// which is closed once they finish. Pass a newly built client, never a replaced one.
  public func replaceConnection(with client: any PiholeAPIProviding) {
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
  private func withClient<T>(
    _ body: (any PiholeAPIProviding) async throws -> T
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
  private func startClose(of client: any PiholeAPIProviding) {
    let id = UUID()
    let task = Task { [weak self] in
      await client.close()
      self?.pendingCloses.removeValue(forKey: id)
    }
    pendingCloses[id] = task
  }

  // MARK: - Passthrough methods

  public func addDomain(_ domain: String, to list: DomainListType, comment: String?) async throws -> DomainAddOutcome {
    try await withClient { try await $0.addDomain(domain, to: list, comment: comment) }
  }

  public func deleteDomain(_ domain: String, from list: DomainListType) async throws {
    guard list == .allow else {
      try await withClient { try await $0.deleteDomain(domain, from: list) }
      return
    }
    let identity = PiholeDomain.identity(domain)
    await acquireDomain(identity)
    defer { releaseDomain(identity) }
    try Task.checkCancellation()
    try await withClient { try await $0.deleteDomain(domain, from: list) }
    cancelRecords(for: identity)
  }

  public func verifyCredential() async throws {
    try await withClient { try await $0.verifyCredential() }
  }

  public func checkStatus() async throws -> BlockingStatus {
    try await withClient { try await $0.checkStatus() }
  }

  public func getQuerySummary() async throws -> QuerySummary {
    try await withClient { try await $0.getQuerySummary() }
  }

  public func updateGravity() async throws {
    try await withClient { try await $0.updateGravity() }
  }

  public func setBlocking(enabled: Bool, duration: TimeInterval?) async throws {
    try await withClient { try await $0.setBlocking(enabled: enabled, duration: duration) }
  }

  public func getRecentBlocked(forClientIp: String?, interval: DateInterval) async throws -> [BlockedDomain] {
    try await withClient { try await $0.getRecentBlocked(forClientIp: forClientIp, interval: interval) }
  }

  public func getDomains(from list: DomainListType) async throws -> [DomainEntry] {
    try await withClient { try await $0.getDomains(from: list) }
  }

  public func getDomain(_ domain: String, from list: DomainListType) async throws -> DomainEntry? {
    try await withClient { try await $0.getDomain(domain, from: list) }
  }

  /// Ends every session, including clients replaced while calls were still in
  /// flight, and waits for closes already started for replaced clients.  An
  /// in-flight call on a retired client may fail after this.
  ///
  /// Close is final: pending expiry, retry, and reconciliation work is cancelled.
  /// A user call that completes after close still records its outcome for the next
  /// launch. Repeated calls are no-ops.
  public func close() async {
    guard !isClosed else { return }
    isClosed = true
    reconcileTask?.cancel()
    for task in expiryTasks.values { task.cancel() }
    expiryTasks.removeAll()
    for task in retryTasks.values { task.cancel() }
    retryTasks.removeAll()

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

  /// Test seam: number of background closes still tracked.
  var pendingCloseCount: Int { pendingCloses.count }

  // MARK: - Unblock

  @discardableResult
  public func unblockDomain(
    _ domain: String, duration: TimeInterval?
  ) async throws -> DomainUnblockOutcome {
    let identity = try PiholeDomain.validatedIdentity(domain)
    try Task.checkCancellation()
    let token = "via holeberryapp.com / \(UUID().uuidString)"
    return try await withRetry(.destructive, sleep: retrySleep) {
      try await self.attemptUnblock(identity, duration: duration, token: token)
    }
  }

  private func attemptUnblock(
    _ identity: String, duration: TimeInterval?, token: String
  ) async throws -> DomainUnblockOutcome {
    await acquireDomain(identity)
    defer { releaseDomain(identity) }
    try Task.checkCancellation()
    let comment = duration == nil ? "via holeberryapp.com" : token
    return try await withClient { client in
      let outcome: DomainAddOutcome
      do {
        outcome = try await client.addDomain(identity, to: .allow, comment: comment)
      } catch {
        // An insert may commit before its response is lost. This call's token
        // stays stable across mutation retries, so that attempt can be adopted.
        guard let existing = try? await client.getDomain(identity, from: .allow) else { throw error }
        if existing.comment == token, duration != nil {
          return classifyExisting(
            existing, key: identity, duration: duration, token: token, version: client.version)
        }
        // Failed v6 inserts can use 400, a 201 with processed errors, or an
        // unparseable reply. Resolve them from the row rather than hint text.
        if client.version == .v6 {
          switch error {
          case PiholeError.server(400, _), PiholeError.server(201, _), PiholeError.decoding:
            return classifyExisting(
              existing, key: identity, duration: duration, token: token, version: client.version)
          default:
            break
          }
        }
        throw error
      }
      guard outcome == .added else {
        let existing = try? await client.getDomain(identity, from: .allow)
        return classifyExisting(
          existing, key: identity, duration: duration, token: token, version: client.version)
      }
      if let duration {
        startRecord(domain: identity, duration: duration, uuid: token)
      }
      return .added
    }
  }

  /// Classifies an existing allow entry as request recovery, renewal, promotion, or an unrelated entry.
  ///
  /// A comment matching this request's token recovers its earlier insert and returns `.added`,
  /// starting or resetting the temporary timer even if no local record was saved yet.
  /// A later unblock has a new token: ownership is checked against the saved record's token instead.
  /// On v6, the entry's comment must match that saved token; v5 relies on the local record alone.
  /// A finite duration renews the saved record from now with the selected duration, retaining its token.
  /// A nil duration promotes it by cancelling local cleanup. Neither operation changes the server comment.
  /// Disabled entries always report `.alreadyPresent(enabled: false)` without changing local timers.
  /// Missing entries, missing ownership records, or changed v6 comments report `.alreadyPresent`,
  /// unless the current request's token matched and allowed recovery above.
  private func classifyExisting(
    _ entry: DomainEntry?, key: String, duration: TimeInterval?, token: String, version: ServerVersion
  ) -> DomainUnblockOutcome {
    guard let entry else { return .alreadyPresent(enabled: nil) }
    if entry.enabled == false { return .alreadyPresent(enabled: false) }
    if entry.comment == token, let duration {
      if let record = activeRecords.first(where: { $0.domain == key && $0.uuid == token }) {
        renewRecord(record, duration: duration)
      } else {
        startRecord(domain: key, duration: duration, uuid: token)
      }
      return .added
    }
    if let record = activeRecords.first(where: { $0.domain == key }),
      version == .v5 || entry.comment == record.uuid
    {
      if let duration {
        renewRecord(record, duration: duration)
        return .renewed
      }
      cancelRecords(for: key)
      return .promoted
    }
    return .alreadyPresent(enabled: entry.enabled)
  }

  private func startRecord(domain: String, duration: TimeInterval, uuid: String) {
    cancelRecords(for: domain)
    let record = TempUnblockRecord(domain: domain, uuid: uuid, startDateUTC: Date(), durationSeconds: duration)
    activeRecords.append(record)
    saveRecords()
    startExpiryTask(for: record)
  }

  private func renewRecord(_ record: TempUnblockRecord, duration: TimeInterval) {
    expiryTasks.removeValue(forKey: record.uuid)?.cancel()
    retryTasks.removeValue(forKey: record.uuid)?.cancel()
    guard let index = activeRecords.firstIndex(where: { $0.uuid == record.uuid }) else { return }
    let renewed = TempUnblockRecord(
      domain: record.domain, uuid: record.uuid, startDateUTC: Date(), durationSeconds: duration)
    activeRecords[index] = renewed
    saveRecords()
    startExpiryTask(for: renewed)
  }

  private func cancelRecords(for domain: String) {
    for record in activeRecords where record.domain == domain {
      expiryTasks.removeValue(forKey: record.uuid)?.cancel()
      retryTasks.removeValue(forKey: record.uuid)?.cancel()
    }
    activeRecords.removeAll { $0.domain == domain }
    saveRecords()
  }

  // MARK: - Persistence

  private func restoreFromStorage() -> [TempUnblockRecord] {
    storage.loadTemporaryUnblocks(for: wrapped.id).map { record in
      TempUnblockRecord(
        domain: PiholeDomain.identity(record.domain),
        uuid: record.uuid,
        startDateUTC: record.startDateUTC,
        durationSeconds: record.durationSeconds,
        pendingRemoval: record.pendingRemoval,
        retryCount: record.retryCount
      )
    }
  }

  private func saveRecords() {
    storage.saveTemporaryUnblocks(activeRecords, for: wrapped.id)
  }

  // MARK: - Init-time reconciliation

  /// Only resume unchanged records captured at init, never a later renewal.
  private func reconcileWithServer(_ records: [TempUnblockRecord]) async {
    guard !isClosed else { return }
    let domains = try? await withClient { try await $0.getDomains(from: .allow) }
    guard !isClosed else { return }
    let serverDomains = domains.map { Set($0.map { PiholeDomain.identity($0.domain) }) }
    await withTaskGroup(of: Void.self) { group in
      for record in records {
        group.addTask {
          await self.reconcileRecord(record, serverDomains: serverDomains)
        }
      }
    }
  }

  private func reconcileRecord(_ record: TempUnblockRecord, serverDomains: Set<String>?) async {
    guard !isClosed else { return }
    await acquireDomain(record.domain)
    defer { releaseDomain(record.domain) }
    guard !isClosed, activeRecords.contains(record) else { return }
    if let serverDomains, !serverDomains.contains(record.domain) {
      cancelRecords(for: record.domain)
    } else if record.pendingRemoval {
      scheduleRetry(for: record)
    } else {
      startExpiryTask(for: record)
    }
  }

  // MARK: - Per-domain operations

  /// Exposes the number of calls waiting on a domain gate for tests.
  func domainWaiterCount(for domain: String) -> Int {
    domainWaiters[domain]?.count ?? 0
  }

  private func acquireDomain(_ domain: String) async {
    guard domainWaiters[domain] != nil else {
      domainWaiters[domain] = []
      return
    }
    await withCheckedContinuation { domainWaiters[domain, default: []].append($0) }
  }

  private func releaseDomain(_ domain: String) {
    guard var waiters = domainWaiters[domain], !waiters.isEmpty else {
      domainWaiters.removeValue(forKey: domain)
      return
    }
    let next = waiters.removeFirst()
    domainWaiters[domain] = waiters
    next.resume()
  }

  // MARK: - Expiry

  private func startExpiryTask(for record: TempUnblockRecord) {
    guard !isClosed else { return }
    expiryTasks.removeValue(forKey: record.uuid)?.cancel()
    let remaining = max(0, record.startDateUTC.addingTimeInterval(record.durationSeconds).timeIntervalSinceNow)
    expiryTasks[record.uuid] = Task { [weak self] in
      do {
        try await self?.sleep(remaining)
      } catch {
        return
      }
      await self?.removeExpired(record)
    }
  }

  private enum RemovalOutcome {
    case removed
    case alreadyGone
    case notOurs
    case retry
  }

  private func attemptRemoval(_ record: TempUnblockRecord) async -> RemovalOutcome {
    do {
      return try await withClient { client in
        guard let entry = try await client.getDomain(record.domain, from: .allow) else {
          return .alreadyGone
        }
        if client.version == .v6, entry.comment != record.uuid { return .notOurs }
        try await client.deleteDomain(record.domain, from: .allow)
        return .removed
      }
    } catch PiholeError.unknown, PiholeError.invalidDomain {
      return .alreadyGone
    } catch PiholeError.server(let code, _) where code == 404 {
      return .alreadyGone
    } catch {
      return .retry
    }
  }

  private func removeExpired(_ record: TempUnblockRecord) async {
    await acquireDomain(record.domain)
    defer { releaseDomain(record.domain) }
    guard !isClosed, !Task.isCancelled else { return }
    // Keep the gate through both network awaits and local updates. A renewal
    // must wait for any DELETE already sent, then inspect the resulting entry.
    let outcome = await attemptRemoval(record)
    guard !isClosed else { return }
    switch outcome {
    case .removed, .alreadyGone:
      finalizeExpiry(uuid: record.uuid, domain: record.domain)
    case .notOurs:
      finalizeExpiry(uuid: record.uuid, domain: record.domain, notify: false)
    case .retry:
      logger.warning("Expiry cleanup failed, will retry: \(record.domain)")
      if let index = activeRecords.firstIndex(where: { $0.uuid == record.uuid }) {
        activeRecords[index].pendingRemoval = true
        activeRecords[index].retryCount += 1
        saveRecords()
        scheduleRetry(for: activeRecords[index])
      }
    }
  }

  private func scheduleRetry(for record: TempUnblockRecord) {
    guard !isClosed else { return }
    retryTasks.removeValue(forKey: record.uuid)?.cancel()
    retryTasks[record.uuid] = Task { [weak self] in
      guard let self else { return }
      let backoff = self.backoffIntervals[min(record.retryCount, self.backoffIntervals.count - 1)]
      do {
        try await self.sleep(backoff)
      } catch {
        return
      }
      await self.removeExpired(record)
    }
  }

  /// Drops the record after expiry cleanup. Ownership changes finish silently:
  /// the entry remains allowed, so an unblock-ended notification would mislead.
  private func finalizeExpiry(uuid: String, domain: String, notify: Bool = true) {
    expiryTasks.removeValue(forKey: uuid)?.cancel()
    retryTasks.removeValue(forKey: uuid)?.cancel()
    activeRecords.removeAll { $0.uuid == uuid }
    saveRecords()
    guard notify else { return }
    notificationCenter.post(
      name: .domainUnblockExpired,
      object: nil,
      userInfo: [AppNotificationUserInfoKey.domain: domain]
    )
  }
}

import Foundation

// MARK: - Unblock

extension DomainUnblockCoordinator {
  func attemptUnblock(
    _ identity: String, duration: TimeInterval?, token: String
  ) async throws -> DomainUnblockOutcome {
    await acquireDomain(identity)
    defer { releaseDomain(identity) }
    try Task.checkCancellation()
    let comment = policy.comment(forToken: duration == nil ? nil : token)
    return try await connection.withClient { client in
      let outcome: DomainAddOutcome
      do {
        outcome = try await client.addDomain(identity, to: .allow, comment: comment)
      } catch {
        guard let existing = try? await client.getDomain(identity, from: .allow) else { throw error }
        guard
          policy.shouldAdoptAfterFailedAdd(
            error: error, existing: existing, token: token, temporary: duration != nil)
        else {
          throw error
        }
        return classifyExisting(existing, key: identity, duration: duration, token: token)
      }
      guard outcome == .added else {
        let existing = try? await client.getDomain(identity, from: .allow)
        return classifyExisting(existing, key: identity, duration: duration, token: token)
      }
      if let duration {
        startRecord(domain: identity, duration: duration, uuid: token)
      }
      return .added
    }
  }

  /// Classifies an existing allow entry as request recovery, renewal, promotion, or an unrelated entry.
  ///
  /// The policy decides ownership from the entry's comment and the saved record.
  /// A comment matching this request's token recovers its earlier insert and returns `.added`,
  /// starting or resetting the temporary timer even if no local record was saved yet.
  /// A later unblock has a new token: the policy checks ownership against the saved record's token instead.
  /// A finite duration renews the saved record from now with the selected duration, retaining its token.
  /// A nil duration promotes it by cancelling local cleanup. Neither operation changes the server comment.
  /// Disabled entries always report `.alreadyPresent(enabled: false)` without changing local timers.
  /// Missing entries, missing ownership records, or entries the policy does not own report `.alreadyPresent`,
  /// unless the current request's token matched and allowed recovery above.
  private func classifyExisting(
    _ entry: DomainEntry?, key: String, duration: TimeInterval?, token: String
  ) -> DomainUnblockOutcome {
    guard let entry else { return .alreadyPresent(enabled: nil) }
    if entry.enabled == false { return .alreadyPresent(enabled: false) }
    let record = activeRecords.first { $0.domain == key }
    switch policy.classifyExisting(entry, token: token, record: record, temporary: duration != nil) {
    case .recover:
      guard let duration else { return .alreadyPresent(enabled: entry.enabled) }
      if let record = activeRecords.first(where: { $0.domain == key && $0.uuid == token }) {
        renewRecord(record, duration: duration)
      } else {
        startRecord(domain: key, duration: duration, uuid: token)
      }
      return .added
    case .renew:
      guard let record, let duration else { return .alreadyPresent(enabled: entry.enabled) }
      renewRecord(record, duration: duration)
      return .renewed
    case .promote:
      cancelRecords(for: key)
      return .promoted
    case .alreadyPresent(let enabled):
      return .alreadyPresent(enabled: enabled)
    }
  }

  private func startRecord(domain: String, duration: TimeInterval, uuid: String) {
    cancelRecords(for: domain)
    let record = TempUnblockRecord(domain: domain, uuid: uuid, startDateUTC: now(), durationSeconds: duration)
    activeRecords.append(record)
    saveRecords()
    startExpiryTask(for: record)
  }

  private func renewRecord(_ record: TempUnblockRecord, duration: TimeInterval) {
    expiryTasks.removeValue(forKey: record.uuid)?.cancel()
    retryTasks.removeValue(forKey: record.uuid)?.cancel()
    guard let index = activeRecords.firstIndex(where: { $0.uuid == record.uuid }) else { return }
    let renewed = TempUnblockRecord(
      domain: record.domain, uuid: record.uuid, startDateUTC: now(), durationSeconds: duration)
    activeRecords[index] = renewed
    saveRecords()
    startExpiryTask(for: renewed)
  }

  /// Whether an active record exists for this exact hostname. A record pending
  /// removal still counts because its allowlist entry still exists.
  func ownsTemporaryUnblock(_ hostname: String) -> Bool {
    let identity = policy.identity(for: hostname)
    return activeRecords.contains { $0.domain == identity }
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

  func restoreFromStorage() -> [TempUnblockRecord] {
    storage.loadTemporaryUnblocks(for: serverID).map { record in
      TempUnblockRecord(
        domain: policy.identity(for: record.domain),
        uuid: record.uuid,
        startDateUTC: record.startDateUTC,
        durationSeconds: record.durationSeconds,
        pendingRemoval: record.pendingRemoval,
        retryCount: record.retryCount
      )
    }
  }

  func saveRecords() {
    // After a delete the key must stay gone, even if late work finishes.
    guard !forgotten else { return }
    storage.saveTemporaryUnblocks(activeRecords, for: serverID)
  }

  // MARK: - Init-time reconciliation

  /// Only resume unchanged records captured at init, never a later renewal.
  /// A reconcile already running when `stop()` is called finishes; the timer
  /// starts it requests are blocked by `startExpiryTask` and `scheduleRetry`.
  func reconcileWithServer(_ records: [TempUnblockRecord]) async {
    beginWork()
    defer { endWork() }
    let domains = try? await connection.withClient { try await $0.getDomains(from: .allow) }
    let serverDomains = domains.map { Set($0.map { policy.identity(for: $0.domain) }) }
    await withTaskGroup(of: Void.self) { group in
      for record in records {
        group.addTask {
          await self.reconcileRecord(record, serverDomains: serverDomains)
        }
      }
    }
  }

  private func reconcileRecord(_ record: TempUnblockRecord, serverDomains: Set<String>?) async {
    await acquireDomain(record.domain)
    defer { releaseDomain(record.domain) }
    guard activeRecords.contains(record) else { return }
    if let serverDomains, !serverDomains.contains(record.domain) {
      cancelRecords(for: record.domain)
    } else if record.pendingRemoval {
      scheduleRetry(for: record)
    } else {
      startExpiryTask(for: record)
    }
  }
}

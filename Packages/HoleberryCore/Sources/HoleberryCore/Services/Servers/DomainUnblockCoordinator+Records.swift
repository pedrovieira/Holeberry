import Foundation

// MARK: - Unblock

extension DomainUnblockCoordinator {
  func attemptUnblock(
    _ identity: String, duration: TimeInterval?, token: String
  ) async throws -> DomainUnblockOutcome {
    await acquireDomain(identity)
    defer { releaseDomain(identity) }
    try Task.checkCancellation()
    let comment = duration == nil ? "via holeberryapp.com" : token
    return try await connection.withClient { client in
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

  func restoreFromStorage() -> [TempUnblockRecord] {
    storage.loadTemporaryUnblocks(for: serverID).map { record in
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

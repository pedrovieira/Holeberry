import Foundation

// MARK: - Per-domain operations

extension DomainUnblockCoordinator {
  /// Exposes the number of calls waiting on a domain gate for tests.
  func domainWaiterCount(for domain: String) -> Int {
    domainWaiters[domain]?.count ?? 0
  }

  func acquireDomain(_ domain: String) async {
    guard domainWaiters[domain] != nil else {
      domainWaiters[domain] = []
      return
    }
    await withCheckedContinuation { domainWaiters[domain, default: []].append($0) }
  }

  func releaseDomain(_ domain: String) {
    guard var waiters = domainWaiters[domain], !waiters.isEmpty else {
      domainWaiters.removeValue(forKey: domain)
      return
    }
    let next = waiters.removeFirst()
    domainWaiters[domain] = waiters
    next.resume()
  }

  // MARK: - Expiry

  func startExpiryTask(for record: TempUnblockRecord) {
    guard !stopped else { return }
    expiryTasks.removeValue(forKey: record.uuid)?.cancel()
    let remaining = max(0, record.startDateUTC.addingTimeInterval(record.durationSeconds).timeIntervalSince(now()))
    expiryTasks[record.uuid] = spawner.spawn { [weak self] in
      do {
        try await self?.sleep(remaining)
      } catch {
        return
      }
      await self?.removeExpired(record)
    }
  }

  func attemptRemoval(_ record: TempUnblockRecord) async -> RemovalOutcome {
    do {
      return try await connection.withClient { client in
        guard let entry = try await client.getDomain(record.domain, from: .allow) else {
          return .alreadyGone
        }
        guard policy.isOwned(entry, by: record) else { return .notOurs }
        try await client.deleteDomain(record.domain, from: .allow)
        return .removed
      }
    } catch {
      return policy.removalOutcome(for: error)
    }
  }

  private func removeExpired(_ record: TempUnblockRecord) async {
    beginWork()
    defer { endWork() }
    await acquireDomain(record.domain)
    defer { releaseDomain(record.domain) }
    guard !stopped, !Task.isCancelled else { return }
    // The record waits with no timer and no used retry step; the network returning removes it.
    guard reachability.isConnected else {
      if let index = activeRecords.firstIndex(where: { $0.uuid == record.uuid }) {
        activeRecords[index].pendingRemoval = true
        saveRecords()
      }
      return
    }
    // Keep the gate through both network awaits and local updates. A renewal
    // must wait for any DELETE already sent, then inspect the resulting entry.
    activeRemovals.insert(record.uuid)
    defer { activeRemovals.remove(record.uuid) }
    let pathGeneration = reachability.pathGeneration
    let outcome = await attemptRemoval(record)
    switch outcome {
    case .removed, .alreadyGone:
      finalizeExpiry(uuid: record.uuid, domain: record.domain)
    case .notOurs:
      finalizeExpiry(uuid: record.uuid, domain: record.domain, notify: false)
    case .retry:
      logger.warning("Expiry cleanup failed, will retry: \(record.domain)")
      guard let index = activeRecords.firstIndex(where: { $0.uuid == record.uuid }) else { return }
      activeRecords[index].pendingRemoval = true
      if reachability.wasInterrupted(since: pathGeneration) {
        saveRecords()
        if reachability.isConnected {
          removeNow(activeRecords[index])
        }
      } else {
        activeRecords[index].retryCount += 1
        saveRecords()
        scheduleRetry(for: activeRecords[index])
      }
    }
  }

  /// Removes without a backoff, and replaces a sleeping retry.
  func removeNow(_ record: TempUnblockRecord) {
    guard !stopped else { return }
    retryTasks.removeValue(forKey: record.uuid)?.cancel()
    retryTasks[record.uuid] = spawner.spawn { [weak self] in
      await self?.removeExpired(record)
    }
  }

  /// Called when the network returns or changes; a removal that is already running handles its own result.
  func retryPendingRemovals() {
    for record in activeRecords where record.pendingRemoval && !activeRemovals.contains(record.uuid) {
      removeNow(record)
    }
  }

  func scheduleRetry(for record: TempUnblockRecord) {
    guard !stopped, reachability.isConnected else { return }
    retryTasks.removeValue(forKey: record.uuid)?.cancel()
    retryTasks[record.uuid] = spawner.spawn { [weak self] in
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

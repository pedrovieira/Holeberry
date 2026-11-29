import Defaults
import Foundation
import Testing

@testable import HoleberryCore

@MainActor
@Suite("Temporary unblock concurrency")
struct TempUnblockConcurrencyTests {
  enum CleanupPhase: CaseIterable {
    case lookup
    case delete
  }

  /// Intentionally ignores cancellation until released, like work already in flight.
  @MainActor
  private final class Sleeps {
    var waiting: [CheckedContinuation<Void, any Error>] = []

    func sleep(_ duration: TimeInterval) async throws {
      try await withCheckedThrowingContinuation { waiting.append($0) }
    }

    func releaseFirst() {
      waiting.removeFirst().resume()
    }

    func cancelAll() {
      let pending = waiting
      waiting.removeAll()
      for continuation in pending { continuation.resume(throwing: CancellationError()) }
    }
  }

  @MainActor
  private final class Server {
    var entries: [String: DomainEntry] = [:]

    func configure(_ mock: MockPiholeAPI) {
      mock.addDomainHandler = { domain, _, comment in
        guard self.entries[domain] == nil else { return .alreadyPresent }
        self.entries[domain] = DomainEntry(id: 1, domain: domain, type: 0, comment: comment, enabled: true)
        return .added
      }
      mock.getDomainHandler = { domain in self.entries[domain] }
      mock.deleteDomainHandler = { domain, _ in self.entries[domain] = nil }
    }
  }

  @Test(
    "An in-flight cleanup finishes before a fresh temporary or permanent unblock",
    arguments: CleanupPhase.allCases, [TimeInterval?.none, .some(3600)])
  func cleanupBeforeUnblock(phase: CleanupPhase, duration: TimeInterval?) async throws {
    let mock = MockPiholeAPI()
    let server = Server()
    server.configure(mock)
    let suite = TestDefaults.makeSuite()
    let sleeps = Sleeps()
    defer { sleeps.cancelAll() }
    var network: CheckedContinuation<Void, Never>?
    mock.getDomainHandler = { domain in
      if phase == .lookup, mock.getDomainCallCount == 1 {
        await withCheckedContinuation { network = $0 }
      }
      return server.entries[domain]
    }
    mock.deleteDomainHandler = { domain, _ in
      if phase == .delete {
        await withCheckedContinuation { network = $0 }
      }
      server.entries[domain] = nil
    }
    let decorator = TemporaryUnblockPiholeServiceDecorator(
      service: mock, store: TempUnblockRecordStore(serverID: mock.id, storage: makeTestStorage(appLocalSuite: suite)),
      sleep: sleeps.sleep)
    _ = try await decorator.unblockDomain("x.com", duration: 300)
    await waitUntil { sleeps.waiting.count == 1 }
    sleeps.releaseFirst()
    await waitUntil { network != nil }

    var started = false
    var finished = false
    let unblock = Task {
      started = true
      defer { finished = true }
      return try await decorator.unblockDomain("X.COM", duration: duration)
    }
    await waitUntil { started }
    await settle()
    #expect(!finished, "The new unblock must wait for the old network operation")
    // A different domain can still proceed while this cleanup is suspended.
    #expect(try await decorator.unblockDomain("other.com", duration: nil) == .added)
    network?.resume()

    #expect(try await unblock.value == .added)
    await settle()
    #expect(server.entries["x.com"] != nil)
    let records = Defaults[.tempUnblocks(for: mock.id, suite: suite)]
    if duration != nil {
      let record = try #require(records.first)
      #expect(record.durationSeconds == 3600)
      #expect(!record.pendingRemoval)
      #expect(record.uuid == server.entries["x.com"]?.comment)
      #expect(record.uuid == mock.addDomainLastComment)
    } else {
      #expect(records.isEmpty)
    }
  }

  @Test("A failed expiry or retry cannot mark a renewed record for deletion", arguments: [false, true])
  func failedCleanupBeforeRenewal(isRetry: Bool) async throws {
    let mock = MockPiholeAPI()
    let server = Server()
    server.configure(mock)
    let suite = TestDefaults.makeSuite()
    let sleeps = Sleeps()
    defer { sleeps.cancelAll() }
    var network: CheckedContinuation<Void, any Error>?
    var pauseLookup = !isRetry
    mock.getDomainHandler = { domain in
      if pauseLookup {
        pauseLookup = false
        try await withCheckedThrowingContinuation { network = $0 }
      }
      return server.entries[domain]
    }
    mock.deleteDomainHandler = { _, _ in throw PiholeError.server(500, "Offline") }
    let decorator = TemporaryUnblockPiholeServiceDecorator(
      service: mock, store: TempUnblockRecordStore(serverID: mock.id, storage: makeTestStorage(appLocalSuite: suite)),
      sleep: sleeps.sleep)
    _ = try await decorator.unblockDomain("x.com", duration: 300)
    await waitUntil { sleeps.waiting.count == 1 }
    sleeps.releaseFirst()
    if isRetry {
      await waitUntil { sleeps.waiting.count == 1 }
      pauseLookup = true
      sleeps.releaseFirst()
    }
    await waitUntil { network != nil }
    var started = false
    let unblock = Task {
      started = true
      return try await decorator.unblockDomain("x.com", duration: 3600)
    }
    await waitUntil { started }
    await settle()
    pauseLookup = false
    network?.resume(throwing: CancellationError())
    #expect(try await unblock.value == .renewed)
    await settle()

    let renewed = try #require(Defaults[.tempUnblocks(for: mock.id, suite: suite)].first)
    #expect(renewed.durationSeconds == 3600)
    #expect(!renewed.pendingRemoval)
    #expect(renewed.retryCount == 0)
    #expect(server.entries["x.com"] != nil)
  }

  @Test(
    "Late expiry and retry wakeups cannot delete renewed or promoted entries",
    arguments: [false, true], [false, true])
  func staleWakeup(isRetry: Bool, permanent: Bool) async throws {
    let mock = MockPiholeAPI()
    let server = Server()
    server.configure(mock)
    let suite = TestDefaults.makeSuite()
    let sleeps = Sleeps()
    defer { sleeps.cancelAll() }
    let decorator = TemporaryUnblockPiholeServiceDecorator(
      service: mock, store: TempUnblockRecordStore(serverID: mock.id, storage: makeTestStorage(appLocalSuite: suite)),
      sleep: sleeps.sleep)
    _ = try await decorator.unblockDomain("x.com", duration: 300)
    await waitUntil { sleeps.waiting.count == 1 }
    if isRetry {
      mock.deleteDomainHandler = { _, _ in throw PiholeError.server(500, "Offline") }
      sleeps.releaseFirst()
      await waitUntil { sleeps.waiting.count == 1 }
      mock.deleteDomainHandler = { domain, _ in server.entries[domain] = nil }
    }
    let outcome = try await decorator.unblockDomain(
      "x.com", duration: permanent ? nil : 3600)
    #expect(outcome == (permanent ? .promoted : .renewed))
    let reads = mock.getDomainCallCount
    sleeps.releaseFirst()
    await settle()

    #expect(mock.getDomainCallCount == reads, "Stale cleanup must exit before contacting Pi-hole")
    #expect(server.entries["x.com"] != nil)
    let records = Defaults[.tempUnblocks(for: mock.id, suite: suite)]
    #expect(records.count == (permanent ? 0 : 1))
    #expect(records.first?.pendingRemoval != true)
  }

  @Test("Explicit allow deletion waits for an in-flight unblock to finish")
  func deleteDuringUnblock() async throws {
    let mock = MockPiholeAPI()
    let suite = TestDefaults.makeSuite()
    let sleeps = Sleeps()
    defer { sleeps.cancelAll() }
    var network: CheckedContinuation<Void, Never>?
    var entry: DomainEntry?
    mock.addDomainHandler = { domain, _, comment in
      await withCheckedContinuation { network = $0 }
      entry = DomainEntry(id: 1, domain: domain, type: 0, comment: comment)
      return .added
    }
    mock.deleteDomainHandler = { _, _ in entry = nil }
    let decorator = TemporaryUnblockPiholeServiceDecorator(
      service: mock, store: TempUnblockRecordStore(serverID: mock.id, storage: makeTestStorage(appLocalSuite: suite)),
      sleep: sleeps.sleep)
    let unblock = Task { try await decorator.unblockDomain("x.com", duration: 300) }
    await waitUntil { network != nil }
    var started = false
    let deletion = Task {
      started = true
      try await decorator.deleteDomain("X.COM", from: .allow)
    }
    await waitUntil { started }
    await settle()
    network?.resume()
    _ = try await unblock.value
    try await deletion.value

    #expect(entry == nil)
    #expect(Defaults[.tempUnblocks(for: mock.id, suite: suite)].isEmpty)
  }

  @Test("A cancelled queued unblock does not mutate the entry or strand the next request")
  func cancelledWaiter() async throws {
    let mock = MockPiholeAPI()
    let server = Server()
    server.configure(mock)
    let sleeps = Sleeps()
    defer { sleeps.cancelAll() }
    var network: CheckedContinuation<Void, Never>?
    mock.addDomainHandler = { domain, _, comment in
      if mock.addDomainCallCount == 1 {
        await withCheckedContinuation { network = $0 }
        server.entries[domain] = DomainEntry(id: 1, domain: domain, type: 0, comment: comment)
        return .added
      }
      return .alreadyPresent
    }
    let decorator = TemporaryUnblockPiholeServiceDecorator(
      service: mock,
      store: TempUnblockRecordStore(
        serverID: mock.id, storage: makeTestStorage(appLocalSuite: TestDefaults.makeSuite())), sleep: sleeps.sleep)
    let first = Task { try await decorator.unblockDomain("x.com", duration: 300) }
    await waitUntil { network != nil }
    var started = false
    let cancelled = Task {
      started = true
      return try await decorator.unblockDomain("x.com", duration: 3600)
    }
    await waitUntil { started }
    await settle()
    cancelled.cancel()
    let next = Task { try await decorator.unblockDomain("x.com", duration: nil) }
    await settle()
    network?.resume()
    _ = try await first.value

    await #expect(throws: CancellationError.self) { _ = try await cancelled.value }
    #expect(try await next.value == .promoted)
    #expect(mock.addDomainCallCount == 2, "The cancelled request must never reach Pi-hole")
  }

  @Test(
    "Delayed startup reconciliation cannot overwrite a renewal or promotion",
    arguments: [false, true], [false, true])
  func staleReconciliation(fails: Bool, permanent: Bool) async throws {
    let mock = MockPiholeAPI()
    let server = Server()
    server.configure(mock)
    let suite = TestDefaults.makeSuite()
    let sleeps = Sleeps()
    defer { sleeps.cancelAll() }
    let token = "via holeberryapp.com / \(UUID().uuidString)"
    server.entries["x.com"] = DomainEntry(id: 1, domain: "x.com", type: 0, comment: token)
    Defaults[.tempUnblocks(for: mock.id, suite: suite)] = [
      TempUnblockRecord(
        domain: "x.com", uuid: token, startDateUTC: Date(), durationSeconds: 300,
        pendingRemoval: true, retryCount: 2)
    ]
    var network: CheckedContinuation<[DomainEntry], any Error>?
    mock.getDomainsHandler = { _ in
      try await withCheckedThrowingContinuation { network = $0 }
    }
    let decorator = TemporaryUnblockPiholeServiceDecorator(
      service: mock, store: TempUnblockRecordStore(serverID: mock.id, storage: makeTestStorage(appLocalSuite: suite)),
      sleep: sleeps.sleep)
    await waitUntil { network != nil }
    let outcome = try await decorator.unblockDomain(
      "x.com", duration: permanent ? nil : 3600)
    #expect(outcome == (permanent ? .promoted : .renewed))
    if fails {
      network?.resume(throwing: URLError(.timedOut))
    } else {
      // The list response predates the unblock, so its missing row is stale.
      network?.resume(returning: [])
    }
    await settle()

    let records = Defaults[.tempUnblocks(for: mock.id, suite: suite)]
    #expect(records.count == (permanent ? 0 : 1))
    #expect(records.first?.pendingRemoval != true)
    #expect(sleeps.waiting.count == (permanent ? 0 : 1), "Only the current timer should be scheduled")
    #expect(server.entries["x.com"] != nil)
  }

  @Test("A busy restored domain does not delay restoring other domains' timers")
  func independentReconciliation() async throws {
    let mock = MockPiholeAPI()
    let server = Server()
    server.configure(mock)
    let suite = TestDefaults.makeSuite()
    let sleeps = Sleeps()
    defer { sleeps.cancelAll() }
    let records = ["x.com", "y.com"].map {
      TempUnblockRecord(domain: $0, uuid: UUID().uuidString, startDateUTC: Date(), durationSeconds: 300)
    }
    Defaults[.tempUnblocks(for: mock.id, suite: suite)] = records
    for record in records {
      server.entries[record.domain] = DomainEntry(id: 1, domain: record.domain, type: 0, comment: record.uuid)
    }
    var listing: CheckedContinuation<[DomainEntry], Never>?
    var addition: CheckedContinuation<Void, Never>?
    mock.getDomainsHandler = { _ in await withCheckedContinuation { listing = $0 } }
    mock.addDomainHandler = { _, _, _ in
      await withCheckedContinuation { addition = $0 }
      return .alreadyPresent
    }
    let decorator = TemporaryUnblockPiholeServiceDecorator(
      service: mock, store: TempUnblockRecordStore(serverID: mock.id, storage: makeTestStorage(appLocalSuite: suite)),
      sleep: sleeps.sleep)
    await waitUntil { listing != nil }
    let renewal = Task { try await decorator.unblockDomain("x.com", duration: 3600) }
    await waitUntil { addition != nil }
    listing?.resume(returning: Array(server.entries.values))
    await settle()

    #expect(sleeps.waiting.count == 1, "y.com's timer must start while x.com's request is still waiting")
    addition?.resume()
    #expect(try await renewal.value == .renewed)
    await settle()
    #expect(sleeps.waiting.count == 2)
  }

  @Test("Reconciliation keeps a record another connection renewed")
  func reconcileKeepsARenewedRecord() async throws {
    let storage = MockAppStorage()
    let serverID = UUID()
    let saved = TempUnblockRecord(
      domain: "x.com", uuid: "tok", startDateUTC: Date(), durationSeconds: 300)
    storage.temporaryUnblocks[serverID] = [saved]
    let mock = MockPiholeAPI(id: serverID)
    var listing: CheckedContinuation<[DomainEntry], any Error>?
    mock.getDomainsHandler = { _ in try await withCheckedThrowingContinuation { listing = $0 } }
    let sleeps = Sleeps()
    defer { sleeps.cancelAll() }
    let decorator = TemporaryUnblockPiholeServiceDecorator(
      service: mock, store: TempUnblockRecordStore(serverID: serverID, storage: storage),
      retrySleep: { _ in }, sleep: { try await sleeps.sleep($0) })
    await waitUntil { listing != nil }

    // The successor connection renewed the record while the listing was in flight.
    let renewed = TempUnblockRecord(
      domain: saved.domain, uuid: saved.uuid, startDateUTC: saved.startDateUTC.addingTimeInterval(60),
      durationSeconds: 3600)
    TempUnblockRecordStore(serverID: serverID, storage: storage).upsert(renewed)

    // The listing predates the renewal, so its missing row must not win.
    listing?.resume(returning: [])
    await settle()

    #expect(
      storage.temporaryUnblocks[serverID] == [renewed],
      "Reconciliation must not remove a record another connection renewed")
  }

  // MARK: - Retirement

  /// Builds a connection with one parked expiry timer for `domain`.
  private func parkedTimer(
    domain: String, suite: UserDefaults, sleeps: Sleeps
  ) async throws -> (MockPiholeAPI, TemporaryUnblockPiholeServiceDecorator) {
    let mock = MockPiholeAPI()
    Server().configure(mock)
    let decorator = TemporaryUnblockPiholeServiceDecorator(
      service: mock, store: TempUnblockRecordStore(serverID: mock.id, storage: makeTestStorage(appLocalSuite: suite)),
      retrySleep: { _ in },
      sleep: { try await sleeps.sleep($0) })
    _ = try await decorator.unblockDomain(domain, duration: 300)
    await waitUntil { sleeps.waiting.count == 1 }
    return (mock, decorator)
  }

  @Test("An unblock that commits while its connection retires keeps a record and a timer")
  func committedUnblockSurvivesRetirement() async throws {
    let mock = MockPiholeAPI()
    let suite = TestDefaults.makeSuite()
    let sleeps = Sleeps()
    defer { sleeps.cancelAll() }
    var addGate: CheckedContinuation<Void, Never>?
    mock.addDomainHandler = { _, _, _ in
      await withCheckedContinuation { addGate = $0 }
      return .added
    }
    let decorator = TemporaryUnblockPiholeServiceDecorator(
      service: mock, store: TempUnblockRecordStore(serverID: mock.id, storage: makeTestStorage(appLocalSuite: suite)),
      retrySleep: { _ in },
      sleep: { try await sleeps.sleep($0) })

    let unblock = Task { try await decorator.unblockDomain("x.com", duration: 300) }
    await waitUntil { addGate != nil }

    // The edit replaces the connection while the add is still on the wire.
    await decorator.logout()
    addGate?.resume()
    addGate = nil
    let outcome = try await unblock.value

    #expect(outcome == .added)
    #expect(
      Defaults[.tempUnblocks(for: mock.id, suite: suite)].count == 1,
      "A committed timed add must keep the record that ends it")
    #expect(sleeps.waiting.count == 1, "...and the timer that removes the entry")
  }

  @Test("Expiry leaves a record another connection renewed")
  func expiryDoesNotRemoveARenewedRecord() async throws {
    let suite = TestDefaults.makeSuite()
    let sleeps = Sleeps()
    defer { sleeps.cancelAll() }
    let (mock, decorator) = try await parkedTimer(domain: "x.com", suite: suite, sleeps: sleeps)
    let saved = try #require(Defaults[.tempUnblocks(for: mock.id, suite: suite)].first)

    // The replacement renewed the same token while this timer was parked.
    let renewed = TempUnblockRecord(
      domain: saved.domain,
      uuid: saved.uuid,
      startDateUTC: saved.startDateUTC.addingTimeInterval(60),
      durationSeconds: 3600)
    Defaults[.tempUnblocks(for: mock.id, suite: suite)] = [renewed]

    sleeps.releaseFirst()
    await settle()

    #expect(
      Defaults[.tempUnblocks(for: mock.id, suite: suite)] == [renewed],
      "A stale expiry must not delete the record another connection owns now")
    #expect(mock.deleteDomainCallCount == 0, "...nor the entry that record guards")
  }

  @Test("A failed retry does not resurrect a record another connection removed")
  func failedRetryDoesNotResurrectARemovedRecord() async throws {
    let mock = MockPiholeAPI(version: .v6)
    let suite = TestDefaults.makeSuite()
    let sleeps = Sleeps()
    defer { sleeps.cancelAll() }
    mock.getDomainsStub = .success([DomainEntry(id: 1, domain: "x.com", type: 0, comment: "tok")])
    mock.getDomainStub = .success(DomainEntry(id: 1, domain: "x.com", type: 0, comment: "tok"))
    mock.deleteDomainStub = .failure(PiholeError.server(500, "Overloaded"))
    let record = TempUnblockRecord(
      domain: "x.com", uuid: "tok", startDateUTC: Date(), durationSeconds: 300,
      pendingRemoval: true, retryCount: 0)
    Defaults[.tempUnblocks(for: mock.id, suite: suite)] = [record]
    let decorator = TemporaryUnblockPiholeServiceDecorator(
      service: mock,
      store: TempUnblockRecordStore(
        serverID: mock.id, storage: makeTestStorage(appLocalSuite: suite)), retrySleep: { _ in },
      sleep: { try await sleeps.sleep($0) })
    await waitUntil { sleeps.waiting.count == 1 }

    // The replacement promoted the unblock to permanent and dropped the record.
    Defaults[.tempUnblocks(for: mock.id, suite: suite)] = []

    sleeps.releaseFirst()
    await settle()

    #expect(
      Defaults[.tempUnblocks(for: mock.id, suite: suite)].isEmpty,
      "A stale retry must not re-insert a record another connection removed")
    #expect(sleeps.waiting.count == 0, "...nor schedule another attempt")
  }

  @Test("A retired connection still ends the unblock it wrote")
  func retiredConnectionEndsItsOwnUnblock() async throws {
    let suite = TestDefaults.makeSuite()
    let sleeps = Sleeps()
    defer { sleeps.cancelAll() }
    let (mock, decorator) = try await parkedTimer(domain: "x.com", suite: suite, sleeps: sleeps)

    await decorator.logout()
    sleeps.releaseFirst()
    await settle()

    #expect(mock.deleteDomainCallCount == 1, "The entry lives on the host this connection wrote")
    #expect(mock.deleteDomainLastDomain == "x.com")
  }

  @Test("A retired connection is freed while its removal retry waits")
  func retiredConnectionIsFreedDuringRetry() async throws {
    let mock = MockPiholeAPI()
    let suite = TestDefaults.makeSuite()
    let sleeps = Sleeps()
    defer { sleeps.cancelAll() }
    Server().configure(mock)
    mock.deleteDomainHandler = { _, _ in throw PiholeError.server(500, "Offline") }
    var decorator: TemporaryUnblockPiholeServiceDecorator? = TemporaryUnblockPiholeServiceDecorator(
      service: mock, store: TempUnblockRecordStore(serverID: mock.id, storage: makeTestStorage(appLocalSuite: suite)),
      retrySleep: { _ in },
      sleep: { try await sleeps.sleep($0) })
    weak var weakDecorator = decorator
    _ = try await decorator?.unblockDomain("x.com", duration: 300)
    await waitUntil { sleeps.waiting.count == 1 }

    await decorator?.logout()
    // The expiry fails, so cleanup parks in its retry backoff holding the
    // connection only weakly.
    sleeps.releaseFirst()
    await waitUntil { sleeps.waiting.count == 1 }
    decorator = nil
    await settle()

    #expect(weakDecorator == nil, "The retry timer must not keep a retired connection alive")
  }

  @Test("Logout does not stop a restored record from arming its timer")
  func logoutKeepsRestoredTimers() async throws {
    let mock = MockPiholeAPI()
    let suite = TestDefaults.makeSuite()
    let sleeps = Sleeps()
    defer { sleeps.cancelAll() }
    var listing: CheckedContinuation<[DomainEntry], any Error>?
    mock.getDomainsHandler = { _ in try await withCheckedThrowingContinuation { listing = $0 } }
    Defaults[.tempUnblocks(for: mock.id, suite: suite)] = [
      TempUnblockRecord(domain: "x.com", uuid: "restored-token", startDateUTC: Date(), durationSeconds: 300)
    ]
    let decorator = TemporaryUnblockPiholeServiceDecorator(
      service: mock, store: TempUnblockRecordStore(serverID: mock.id, storage: makeTestStorage(appLocalSuite: suite)),
      retrySleep: { _ in },
      sleep: { try await sleeps.sleep($0) })
    await waitUntil { listing != nil }

    await decorator.logout()
    listing?.resume(returning: [DomainEntry(id: 1, domain: "x.com", type: 0, comment: "restored-token")])
    listing = nil
    await settle()

    #expect(sleeps.waiting.count == 1, "Reconciliation after logout must still schedule the expiry")
  }

  @Test("A retired connection does not overwrite its successor's records")
  func retiredConnectionDoesNotClobberRecords() async throws {
    let suite = TestDefaults.makeSuite()
    let sleeps = Sleeps()
    defer { sleeps.cancelAll() }
    let (mock, decorator) = try await parkedTimer(domain: "x.com", suite: suite, sleeps: sleeps)

    await decorator.logout()
    // What the successor connection for the same server id saved meanwhile.
    let successorRecord = TempUnblockRecord(
      domain: "y.com", uuid: "successor-token", startDateUTC: Date(), durationSeconds: 600)
    Defaults[.tempUnblocks(for: mock.id, suite: suite)] = [successorRecord]

    sleeps.releaseFirst()
    await settle()

    #expect(
      Defaults[.tempUnblocks(for: mock.id, suite: suite)] == [successorRecord],
      "A retired connection must not write its stale record list over the successor's")
  }
}

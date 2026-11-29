import Foundation
import Testing

@testable import HoleberryCore

private final class PostedDomains: @unchecked Sendable {
  var values: [String] = []
}

@MainActor
@Suite("Connection swap with in-flight calls")
struct ConnectionSwapInFlightTests {
  @MainActor
  private final class Fixture {
    let suite: UserDefaults
    let storage: ConcreteAppStorage
    let oldClient: MockPiholeAPI
    let newClient: MockPiholeAPI
    let expiryGate: CallGate
    let retryGate: CallGate
    let notificationCenter: NotificationCenter
    let decorator: TemporaryUnblockPiholeServiceDecorator

    init() {
      let suite = TestDefaults.makeSuite()
      self.suite = suite
      let storage = makeTestStorage(appLocalSuite: suite)
      self.storage = storage
      let oldClient = MockPiholeAPI()
      self.oldClient = oldClient
      let newClient = MockPiholeAPI(id: oldClient.id)
      self.newClient = newClient
      let expiryGate = CallGate()
      self.expiryGate = expiryGate
      let retryGate = CallGate()
      self.retryGate = retryGate
      let notificationCenter = NotificationCenter()
      self.notificationCenter = notificationCenter
      self.decorator = TemporaryUnblockPiholeServiceDecorator(
        service: oldClient,
        storage: storage,
        notificationCenter: notificationCenter,
        retrySleep: { _ in await retryGate.wait() },
        sleep: { _ in await expiryGate.wait() }
      )
    }

    var records: [TempUnblockRecord] {
      storage.loadTemporaryUnblocks(for: oldClient.id)
    }

    func observeExpiry(_ posted: PostedDomains) -> any NSObjectProtocol {
      notificationCenter.addObserver(forName: .domainUnblockExpired, object: nil, queue: nil) { notification in
        if let domain = notification.userInfo?["domain"] as? String {
          posted.values.append(domain)
        }
      }
    }

    func entry(for domain: String, comment: String) -> DomainEntry {
      DomainEntry(id: 1, domain: domain, type: 0, comment: comment, enabled: true)
    }
  }

  @Test("A swap with no in-flight call logs out the old client and the next call uses the new one")
  func swapWithoutInFlightLogsOutOldClient() async throws {
    let fixture = Fixture()
    fixture.decorator.replaceConnection(with: fixture.newClient)
    await waitUntil { fixture.oldClient.logoutCallCount == 1 }
    #expect(fixture.newClient.logoutCallCount == 0)

    #expect(try await fixture.decorator.checkStatus() == .enabled)
    #expect(fixture.newClient.checkStatusCallCount == 1)
    #expect(fixture.oldClient.checkStatusCallCount == 0)
    await settle()
    #expect(fixture.oldClient.logoutCallCount == 1)
  }

  @Test("Swapping to the same client object does nothing")
  func sameClientIsIgnored() async throws {
    let fixture = Fixture()
    fixture.decorator.replaceConnection(with: fixture.oldClient)
    await settle()
    #expect(fixture.oldClient.logoutCallCount == 0)
    #expect(fixture.newClient.logoutCallCount == 0)

    #expect(try await fixture.decorator.checkStatus() == .enabled)
    #expect(fixture.oldClient.checkStatusCallCount == 1)
    #expect(fixture.newClient.checkStatusCallCount == 0)
  }

  @Test("An in-flight temporary unblock finishes on the old client")
  func inFlightTemporaryUnblock() async throws {
    let fixture = Fixture()
    let addGate = CallGate()
    defer { addGate.releaseAll() }
    let posted = PostedDomains()
    let token = fixture.observeExpiry(posted)
    defer { fixture.notificationCenter.removeObserver(token) }
    defer {
      fixture.expiryGate.releaseAll()
      fixture.retryGate.releaseAll()
    }
    fixture.oldClient.addDomainHandler = { _, _, _ in
      await addGate.wait()
      return .added
    }

    let unblock = Task { try await fixture.decorator.unblockDomain("x.com", duration: 300) }
    await waitUntil { addGate.waitingCount == 1 }
    fixture.decorator.replaceConnection(with: fixture.newClient)
    #expect(fixture.oldClient.logoutCallCount == 0)

    addGate.releaseFirst()
    #expect(try await unblock.value == .added)
    await waitUntil { fixture.oldClient.logoutCallCount == 1 }
    #expect(fixture.oldClient.addDomainCallCount == 1)
    #expect(fixture.newClient.addDomainCallCount == 0)
    let records = fixture.records
    #expect(records.count == 1)
    let record = try #require(records.first)
    #expect(record.domain == "x.com")
    await waitUntil { fixture.expiryGate.waitingCount == 1 }

    fixture.newClient.getDomainStub = .success(fixture.entry(for: record.domain, comment: record.uuid))
    fixture.newClient.deleteDomainStub = .success(())
    fixture.expiryGate.releaseFirst()
    await waitUntil { fixture.records.isEmpty }
    #expect(fixture.newClient.getDomainCallCount == 1)
    #expect(fixture.newClient.deleteDomainCallCount == 1)
    #expect(fixture.oldClient.getDomainCallCount == 0)
    #expect(fixture.oldClient.deleteDomainCallCount == 0)
    #expect(posted.values == ["x.com"])
  }

  @Test("An in-flight permanent unblock tracks no record")
  func inFlightPermanentUnblock() async throws {
    let fixture = Fixture()
    let addGate = CallGate()
    defer { addGate.releaseAll() }
    fixture.oldClient.addDomainHandler = { _, _, _ in
      await addGate.wait()
      return .added
    }

    let unblock = Task { try await fixture.decorator.unblockDomain("perm.com", duration: nil) }
    await waitUntil { addGate.waitingCount == 1 }
    fixture.decorator.replaceConnection(with: fixture.newClient)
    addGate.releaseFirst()

    #expect(try await unblock.value == .added)
    await waitUntil { fixture.oldClient.logoutCallCount == 1 }
    #expect(fixture.oldClient.addDomainLastComment == "via holeberryapp.com")
    #expect(fixture.records.isEmpty)
    #expect(fixture.newClient.addDomainCallCount == 0)
    #expect(fixture.expiryGate.waitingCount == 0)
  }

  @Test("A retry after a swap uses the new client with the same token")
  func retryAfterSwapUsesNewClient() async throws {
    let fixture = Fixture()
    let addGate = CallGate()
    defer { addGate.releaseAll() }
    defer {
      fixture.expiryGate.releaseAll()
      fixture.retryGate.releaseAll()
    }
    fixture.oldClient.addDomainHandler = { _, _, _ in
      await addGate.wait()
      throw PiholeError.network("lost")
    }

    let unblock = Task { try await fixture.decorator.unblockDomain("retry.com", duration: 300) }
    await waitUntil { addGate.waitingCount == 1 }
    fixture.decorator.replaceConnection(with: fixture.newClient)
    addGate.releaseFirst()
    await waitUntil { fixture.retryGate.waitingCount == 1 }
    let token = try #require(fixture.oldClient.addDomainLastComment)
    await waitUntil { fixture.oldClient.logoutCallCount == 1 }
    #expect(fixture.oldClient.addDomainCallCount == 1)
    #expect(fixture.newClient.addDomainCallCount == 0)

    fixture.newClient.addDomainStub = .success(.added)
    fixture.retryGate.releaseFirst()
    #expect(try await unblock.value == .added)
    #expect(fixture.newClient.addDomainCallCount == 1)
    #expect(fixture.newClient.addDomainLastComment == token)
    await waitUntil { fixture.records.count == 1 }
    #expect(fixture.records.first?.uuid == token)
    await waitUntil { fixture.expiryGate.waitingCount == 1 }
  }

  @Test("A lost response is recovered from the new client")
  func lostResponseRecoveredFromNewClient() async throws {
    let fixture = Fixture()
    let addGate = CallGate()
    defer { addGate.releaseAll() }
    defer {
      fixture.expiryGate.releaseAll()
      fixture.retryGate.releaseAll()
    }
    fixture.oldClient.addDomainHandler = { _, _, _ in
      await addGate.wait()
      throw PiholeError.network("lost")
    }

    let unblock = Task { try await fixture.decorator.unblockDomain("lost.com", duration: 300) }
    await waitUntil { addGate.waitingCount == 1 }
    fixture.decorator.replaceConnection(with: fixture.newClient)
    addGate.releaseFirst()
    await waitUntil { fixture.retryGate.waitingCount == 1 }
    let token = try #require(fixture.oldClient.addDomainLastComment)

    fixture.newClient.addDomainStub = .success(.alreadyPresent)
    fixture.newClient.getDomainStub = .success(fixture.entry(for: "lost.com", comment: token))
    fixture.retryGate.releaseFirst()
    #expect(try await unblock.value == .added)
    #expect(fixture.newClient.addDomainLastComment == token)
    await waitUntil { fixture.records.count == 1 }
    #expect(fixture.records.first?.uuid == token)
    await waitUntil { fixture.expiryGate.waitingCount == 1 }
  }

  @Test("Unblock recovery reads from the client that sent the add")
  func unblockRecoveryReadsFromAddingClient() async throws {
    let fixture = Fixture()
    let addGate = CallGate()
    defer { addGate.releaseAll() }
    defer {
      fixture.expiryGate.releaseAll()
      fixture.retryGate.releaseAll()
    }
    fixture.oldClient.getDomainHandler = { domain in
      fixture.entry(for: domain, comment: fixture.oldClient.addDomainLastComment ?? "")
    }
    fixture.oldClient.addDomainHandler = { _, _, _ in
      await addGate.wait()
      throw PiholeError.server(400, "exists")
    }

    let unblock = Task { try await fixture.decorator.unblockDomain("recover.com", duration: 300) }
    await waitUntil { addGate.waitingCount == 1 }
    fixture.decorator.replaceConnection(with: fixture.newClient)
    addGate.releaseFirst()

    #expect(try await unblock.value == .added)
    let token = try #require(fixture.oldClient.addDomainLastComment)
    await waitUntil { fixture.oldClient.logoutCallCount == 1 }
    #expect(fixture.oldClient.addDomainCallCount == 1)
    #expect(fixture.oldClient.getDomainCallCount == 1)
    #expect(fixture.newClient.addDomainCallCount == 0)
    #expect(fixture.newClient.getDomainCallCount == 0)
    #expect(fixture.records.count == 1)
    #expect(fixture.records.first?.uuid == token)
    #expect(fixture.oldClient.logoutCallCount == 1)
    #expect(fixture.newClient.logoutCallCount == 0)
  }

  @Test("Expiry cleanup in flight finishes on the old client")
  func inFlightExpiryCleanup() async throws {
    let fixture = Fixture()
    let posted = PostedDomains()
    let token = fixture.observeExpiry(posted)
    defer { fixture.notificationCenter.removeObserver(token) }
    defer { fixture.expiryGate.releaseAll() }
    fixture.oldClient.addDomainStub = .success(.added)
    try await fixture.decorator.unblockDomain("expire.com", duration: 300)
    await waitUntil { fixture.expiryGate.waitingCount == 1 }
    let record = try #require(fixture.records.first)

    fixture.oldClient.getDomainStub = .success(fixture.entry(for: record.domain, comment: record.uuid))
    let deleteGate = CallGate()
    defer { deleteGate.releaseAll() }
    fixture.oldClient.deleteDomainHandler = { _, _ in
      await deleteGate.wait()
    }
    fixture.expiryGate.releaseFirst()
    await waitUntil { deleteGate.waitingCount == 1 }

    fixture.decorator.replaceConnection(with: fixture.newClient)
    await settle()
    #expect(fixture.oldClient.logoutCallCount == 0)

    deleteGate.releaseFirst()
    await waitUntil { fixture.records.isEmpty }
    await waitUntil { fixture.oldClient.logoutCallCount == 1 }
    #expect(fixture.oldClient.deleteDomainCallCount == 1)
    #expect(fixture.newClient.deleteDomainCallCount == 0)
    #expect(fixture.newClient.getDomainCallCount == 0)
    #expect(posted.values == ["expire.com"])
  }

  @Test("Expiry cleanup keeps its client between the read and the delete")
  func expiryCleanupKeepsClientForReadAndDelete() async throws {
    let fixture = Fixture()
    let posted = PostedDomains()
    let observer = fixture.observeExpiry(posted)
    defer { fixture.notificationCenter.removeObserver(observer) }
    defer { fixture.expiryGate.releaseAll() }
    fixture.oldClient.addDomainStub = .success(.added)
    try await fixture.decorator.unblockDomain("expire-one.com", duration: 300)
    await waitUntil { fixture.expiryGate.waitingCount == 1 }
    let record = try #require(fixture.records.first)

    let getGate = CallGate()
    defer { getGate.releaseAll() }
    fixture.oldClient.getDomainHandler = { domain in
      await getGate.wait()
      return fixture.entry(for: domain, comment: record.uuid)
    }
    fixture.oldClient.deleteDomainStub = .success(())
    fixture.expiryGate.releaseFirst()
    await waitUntil { getGate.waitingCount == 1 }

    fixture.decorator.replaceConnection(with: fixture.newClient)
    await settle()
    #expect(fixture.oldClient.logoutCallCount == 0)

    getGate.releaseFirst()
    await waitUntil { fixture.records.isEmpty }
    await settle()
    await waitUntil { fixture.oldClient.logoutCallCount == 1 }
    #expect(fixture.oldClient.getDomainCallCount == 1)
    #expect(fixture.oldClient.deleteDomainCallCount == 1)
    #expect(fixture.newClient.getDomainCallCount == 0)
    #expect(fixture.newClient.deleteDomainCallCount == 0)
    #expect(fixture.oldClient.logoutCallCount == 1)
    #expect(fixture.newClient.logoutCallCount == 0)
    #expect(posted.values == ["expire-one.com"])
  }

  @Test("An expiry retry after a swap deletes through the new client")
  func expiryRetryAfterSwap() async throws {
    let fixture = Fixture()
    let posted = PostedDomains()
    let token = fixture.observeExpiry(posted)
    defer { fixture.notificationCenter.removeObserver(token) }
    defer { fixture.expiryGate.releaseAll() }
    fixture.oldClient.addDomainStub = .success(.added)
    try await fixture.decorator.unblockDomain("retry-expiry.com", duration: 300)
    await waitUntil { fixture.expiryGate.waitingCount == 1 }
    let record = try #require(fixture.records.first)

    fixture.oldClient.getDomainStub = .success(fixture.entry(for: record.domain, comment: record.uuid))
    let deleteGate = CallGate()
    defer { deleteGate.releaseAll() }
    fixture.oldClient.deleteDomainHandler = { _, _ in
      await deleteGate.wait()
      throw PiholeError.network("lost")
    }
    fixture.expiryGate.releaseFirst()
    await waitUntil { deleteGate.waitingCount == 1 }
    fixture.decorator.replaceConnection(with: fixture.newClient)
    deleteGate.releaseFirst()
    await waitUntil { fixture.oldClient.deleteDomainCallCount == 1 && fixture.expiryGate.waitingCount == 1 }
    #expect(fixture.records.first?.pendingRemoval == true)

    fixture.newClient.getDomainStub = .success(fixture.entry(for: record.domain, comment: record.uuid))
    fixture.newClient.deleteDomainStub = .success(())
    fixture.expiryGate.releaseFirst()
    await waitUntil { fixture.records.isEmpty }
    await waitUntil { fixture.oldClient.logoutCallCount == 1 }
    #expect(fixture.newClient.deleteDomainCallCount == 1)
    #expect(fixture.oldClient.deleteDomainCallCount == 1)
    #expect(posted.values == ["retry-expiry.com"])
  }

  @Test("An in-flight read finishes on the old client")
  func inFlightRead() async throws {
    let fixture = Fixture()
    let gate = CallGate()
    defer { gate.releaseAll() }
    fixture.oldClient.checkStatusHandler = {
      await gate.wait()
      return .disabled(remainingSeconds: 5)
    }

    let read = Task { try await fixture.decorator.checkStatus() }
    await waitUntil { gate.waitingCount == 1 }
    fixture.decorator.replaceConnection(with: fixture.newClient)
    #expect(fixture.oldClient.logoutCallCount == 0)

    gate.releaseFirst()
    #expect(try await read.value == .disabled(remainingSeconds: 5))
    await waitUntil { fixture.oldClient.logoutCallCount == 1 }

    #expect(try await fixture.decorator.checkStatus() == .enabled)
    #expect(fixture.newClient.checkStatusCallCount == 1)
    #expect(fixture.oldClient.checkStatusCallCount == 1)
    await settle()
    #expect(fixture.oldClient.logoutCallCount == 1)
  }

  @Test("Several in-flight calls log out the old client once, after the last one")
  func severalInFlightCalls() async throws {
    let fixture = Fixture()
    let statusGate = CallGate()
    let domainsGate = CallGate()
    let addGate = CallGate()
    defer {
      statusGate.releaseAll()
      domainsGate.releaseAll()
      addGate.releaseAll()
    }
    fixture.oldClient.checkStatusHandler = {
      await statusGate.wait()
      return .enabled
    }
    fixture.oldClient.getDomainsHandler = { _ in
      await domainsGate.wait()
      return []
    }
    fixture.oldClient.addDomainHandler = { _, _, _ in
      await addGate.wait()
      return .added
    }

    let status = Task { try await fixture.decorator.checkStatus() }
    let domains = Task { try await fixture.decorator.getDomains(from: .allow) }
    let unblock = Task { try await fixture.decorator.unblockDomain("multi.com", duration: nil) }
    await waitUntil {
      statusGate.waitingCount == 1 && domainsGate.waitingCount == 1 && addGate.waitingCount == 1
    }
    fixture.decorator.replaceConnection(with: fixture.newClient)

    statusGate.releaseFirst()
    _ = try await status.value
    await settle()
    #expect(fixture.oldClient.logoutCallCount == 0)

    domainsGate.releaseFirst()
    _ = try await domains.value
    await settle()
    #expect(fixture.oldClient.logoutCallCount == 0)

    addGate.releaseFirst()
    #expect(try await unblock.value == .added)
    await waitUntil { fixture.oldClient.logoutCallCount == 1 }
    await settle()
    #expect(fixture.oldClient.logoutCallCount == 1)
    #expect(fixture.newClient.logoutCallCount == 0)
  }

  @Test("Two swaps in a row retire each client exactly once")
  func twoSwapsInARow() async throws {
    let fixture = Fixture()
    let third = MockPiholeAPI(id: fixture.oldClient.id)
    let gate = CallGate()
    defer { gate.releaseAll() }
    fixture.oldClient.checkStatusHandler = {
      await gate.wait()
      return .enabled
    }

    let read = Task { try await fixture.decorator.checkStatus() }
    await waitUntil { gate.waitingCount == 1 }
    fixture.decorator.replaceConnection(with: fixture.newClient)
    await settle()
    #expect(fixture.oldClient.logoutCallCount == 0)

    fixture.decorator.replaceConnection(with: third)
    await waitUntil { fixture.newClient.logoutCallCount == 1 }
    await settle()
    #expect(fixture.oldClient.logoutCallCount == 0)
    #expect(third.logoutCallCount == 0)

    gate.releaseFirst()
    _ = try await read.value
    await waitUntil { fixture.oldClient.logoutCallCount == 1 }
    #expect(try await fixture.decorator.checkStatus() == .enabled)
    #expect(third.checkStatusCallCount == 1)
    await settle()
    #expect(fixture.oldClient.logoutCallCount == 1)
    #expect(fixture.newClient.logoutCallCount == 1)
    #expect(third.logoutCallCount == 0)
  }

  @Test("A call queued behind the domain gate uses the new client")
  func queuedCallUsesNewClient() async throws {
    let fixture = Fixture()
    let firstGate = CallGate()
    defer { firstGate.releaseAll() }
    fixture.oldClient.addDomainHandler = { _, _, _ in
      await firstGate.wait()
      return .added
    }

    let first = Task { try await fixture.decorator.unblockDomain("queued.com", duration: nil) }
    await waitUntil { firstGate.waitingCount == 1 }
    let second = Task { try await fixture.decorator.unblockDomain("queued.com", duration: nil) }
    await waitUntil { fixture.decorator.domainWaiterCount(for: "queued.com") == 1 }
    #expect(fixture.oldClient.addDomainCallCount == 1, "the second call waits on the domain gate")

    fixture.newClient.addDomainStub = .success(.added)
    fixture.decorator.replaceConnection(with: fixture.newClient)
    firstGate.releaseFirst()
    #expect(try await first.value == .added)
    #expect(try await second.value == .added)
    #expect(fixture.oldClient.addDomainCallCount == 1)
    #expect(fixture.newClient.addDomainCallCount == 1)
    #expect(fixture.records.isEmpty)
    await waitUntil { fixture.oldClient.logoutCallCount == 1 }
  }

  @Test("A swap leaves records and pending timers untouched")
  func swapLeavesRecordsAndTimersUntouched() async throws {
    let fixture = Fixture()
    defer { fixture.expiryGate.releaseAll() }
    fixture.oldClient.addDomainStub = .success(.added)
    try await fixture.decorator.unblockDomain("keep.com", duration: 300)
    await waitUntil { fixture.expiryGate.waitingCount == 1 }
    let before = fixture.records
    #expect(before.count == 1)

    fixture.decorator.replaceConnection(with: fixture.newClient)
    await settle()
    #expect(fixture.records == before)
    #expect(fixture.expiryGate.waitingCount == 1)
    #expect(fixture.newClient.addDomainCallCount == 0)
  }

  @Test("A non-retryable error after a swap reaches the caller and still logs out the old client")
  func nonRetryableErrorAfterSwap() async throws {
    let fixture = Fixture()
    let gate = CallGate()
    defer { gate.releaseAll() }
    fixture.oldClient.checkStatusHandler = {
      await gate.wait()
      throw PiholeError.unsupported("nope")
    }

    let read = Task { try await fixture.decorator.checkStatus() }
    await waitUntil { gate.waitingCount == 1 }
    fixture.decorator.replaceConnection(with: fixture.newClient)
    gate.releaseFirst()

    await #expect(throws: PiholeError.unsupported("nope")) {
      _ = try await read.value
    }
    await waitUntil { fixture.oldClient.logoutCallCount == 1 }
    await settle()
    #expect(fixture.oldClient.logoutCallCount == 1)
  }

  @Test("A cancelled caller keeps the old client leased until its in-flight call returns")
  func cancelledCallerKeepsLeaseUntilCallReturns() async throws {
    let fixture = Fixture()
    let gate = CallGate()
    defer { gate.releaseAll() }
    fixture.oldClient.checkStatusHandler = {
      await gate.wait()
      return .enabled
    }

    let read = Task { try await fixture.decorator.checkStatus() }
    await waitUntil { gate.waitingCount == 1 }
    fixture.decorator.replaceConnection(with: fixture.newClient)
    read.cancel()
    await settle()
    #expect(fixture.oldClient.logoutCallCount == 0)

    gate.releaseFirst()
    _ = try await read.value
    await waitUntil { fixture.oldClient.logoutCallCount == 1 }
    await settle()
    #expect(fixture.oldClient.logoutCallCount == 1)
  }

  @Test("Decorator logout also logs out a retired client that is still in flight, once")
  func decoratorLogoutLogsOutRetiredClientOnce() async throws {
    let fixture = Fixture()
    let gate = CallGate()
    defer { gate.releaseAll() }
    fixture.oldClient.checkStatusHandler = {
      await gate.wait()
      return .enabled
    }

    let read = Task { try await fixture.decorator.checkStatus() }
    await waitUntil { gate.waitingCount == 1 }
    fixture.decorator.replaceConnection(with: fixture.newClient)
    await fixture.decorator.logout()
    #expect(fixture.newClient.logoutCallCount == 1)
    #expect(fixture.oldClient.logoutCallCount == 1)

    gate.releaseFirst()
    _ = try await read.value
    await settle()
    #expect(fixture.oldClient.logoutCallCount == 1)
    #expect(fixture.newClient.logoutCallCount == 1)
  }
}

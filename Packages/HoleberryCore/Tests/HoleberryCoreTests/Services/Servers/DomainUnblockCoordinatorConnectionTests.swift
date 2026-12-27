import Foundation
import HoleberryCoreTestSupport
import Testing

@testable import HoleberryCore

private final class PostedDomains: @unchecked Sendable {
  var values: [String] = []
}

@MainActor
@Suite("DomainUnblockCoordinator connection swap with in-flight calls")
struct DomainUnblockCoordinatorConnectionTests {
  @MainActor
  private final class Fixture {
    let suite: UserDefaults
    let tempStore: ConcreteTempUnblockStore
    let oldClient: MockPiholeAPI
    let newClient: MockPiholeAPI
    let expiryGate: CallGate
    let retryGate: CallGate
    let notificationCenter: NotificationCenter
    let connection: ServerConnection
    let coordinator: DomainUnblockCoordinator

    init() {
      let suite = TestDefaults.makeSuite()
      self.suite = suite
      let tempStore = makeTestTempUnblockStore(suite: suite)
      self.tempStore = tempStore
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
      let connection = ServerConnection(client: oldClient)
      self.connection = connection
      let coordinator = DomainUnblockCoordinator(
        serverID: oldClient.id,
        connection: connection,
        store: tempStore,
        policy: ConcreteDomainUnblockPolicyFactory().makePolicy(for: .pihole(oldClient.version)),
        notificationCenter: notificationCenter,
        retrySleep: { _ in await retryGate.wait() },
        sleep: { _ in await expiryGate.wait() }
      )
      self.coordinator = coordinator
      coordinator.start()
    }

    var records: [TempUnblockRecord] {
      tempStore.loadTemporaryUnblocks(for: oldClient.id)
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

    let unblock = Task { try await fixture.coordinator.unblockDomain("x.com", duration: 300) }
    await waitUntil { addGate.waitingCount == 1 }
    fixture.connection.replaceConnection(with: fixture.newClient)
    #expect(fixture.oldClient.closeCallCount == 0)

    addGate.releaseFirst()
    #expect(try await unblock.value == .added)
    await waitUntil { fixture.oldClient.closeCallCount == 1 }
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

    let unblock = Task { try await fixture.coordinator.unblockDomain("perm.com", duration: nil) }
    await waitUntil { addGate.waitingCount == 1 }
    fixture.connection.replaceConnection(with: fixture.newClient)
    addGate.releaseFirst()

    #expect(try await unblock.value == .added)
    await waitUntil { fixture.oldClient.closeCallCount == 1 }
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
      throw ServerError.network("lost")
    }

    let unblock = Task { try await fixture.coordinator.unblockDomain("retry.com", duration: 300) }
    await waitUntil { addGate.waitingCount == 1 }
    fixture.connection.replaceConnection(with: fixture.newClient)
    addGate.releaseFirst()
    await waitUntil { fixture.retryGate.waitingCount == 1 }
    let token = try #require(fixture.oldClient.addDomainLastComment)
    await waitUntil { fixture.oldClient.closeCallCount == 1 }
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
      throw ServerError.network("lost")
    }

    let unblock = Task { try await fixture.coordinator.unblockDomain("lost.com", duration: 300) }
    await waitUntil { addGate.waitingCount == 1 }
    fixture.connection.replaceConnection(with: fixture.newClient)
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
      throw ServerError.server(400, "exists")
    }

    let unblock = Task { try await fixture.coordinator.unblockDomain("recover.com", duration: 300) }
    await waitUntil { addGate.waitingCount == 1 }
    fixture.connection.replaceConnection(with: fixture.newClient)
    addGate.releaseFirst()

    #expect(try await unblock.value == .added)
    let token = try #require(fixture.oldClient.addDomainLastComment)
    await waitUntil { fixture.oldClient.closeCallCount == 1 }
    #expect(fixture.oldClient.addDomainCallCount == 1)
    #expect(fixture.oldClient.getDomainCallCount == 1)
    #expect(fixture.newClient.addDomainCallCount == 0)
    #expect(fixture.newClient.getDomainCallCount == 0)
    #expect(fixture.records.count == 1)
    #expect(fixture.records.first?.uuid == token)
    #expect(fixture.oldClient.closeCallCount == 1)
    #expect(fixture.newClient.closeCallCount == 0)
  }

  @Test("Expiry cleanup in flight finishes on the old client")
  func inFlightExpiryCleanup() async throws {
    let fixture = Fixture()
    let posted = PostedDomains()
    let token = fixture.observeExpiry(posted)
    defer { fixture.notificationCenter.removeObserver(token) }
    defer { fixture.expiryGate.releaseAll() }
    fixture.oldClient.addDomainStub = .success(.added)
    try await fixture.coordinator.unblockDomain("expire.com", duration: 300)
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

    fixture.connection.replaceConnection(with: fixture.newClient)
    await settle()
    #expect(fixture.oldClient.closeCallCount == 0)

    deleteGate.releaseFirst()
    await waitUntil { fixture.records.isEmpty }
    await waitUntil { fixture.oldClient.closeCallCount == 1 }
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
    try await fixture.coordinator.unblockDomain("expire-one.com", duration: 300)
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

    fixture.connection.replaceConnection(with: fixture.newClient)
    await settle()
    #expect(fixture.oldClient.closeCallCount == 0)

    getGate.releaseFirst()
    await waitUntil { fixture.records.isEmpty }
    await settle()
    await waitUntil { fixture.oldClient.closeCallCount == 1 }
    #expect(fixture.oldClient.getDomainCallCount == 1)
    #expect(fixture.oldClient.deleteDomainCallCount == 1)
    #expect(fixture.newClient.getDomainCallCount == 0)
    #expect(fixture.newClient.deleteDomainCallCount == 0)
    #expect(fixture.oldClient.closeCallCount == 1)
    #expect(fixture.newClient.closeCallCount == 0)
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
    try await fixture.coordinator.unblockDomain("retry-expiry.com", duration: 300)
    await waitUntil { fixture.expiryGate.waitingCount == 1 }
    let record = try #require(fixture.records.first)

    fixture.oldClient.getDomainStub = .success(fixture.entry(for: record.domain, comment: record.uuid))
    let deleteGate = CallGate()
    defer { deleteGate.releaseAll() }
    fixture.oldClient.deleteDomainHandler = { _, _ in
      await deleteGate.wait()
      throw ServerError.network("lost")
    }
    fixture.expiryGate.releaseFirst()
    await waitUntil { deleteGate.waitingCount == 1 }
    fixture.connection.replaceConnection(with: fixture.newClient)
    deleteGate.releaseFirst()
    await waitUntil { fixture.oldClient.deleteDomainCallCount == 1 && fixture.expiryGate.waitingCount == 1 }
    #expect(fixture.records.first?.pendingRemoval == true)

    fixture.newClient.getDomainStub = .success(fixture.entry(for: record.domain, comment: record.uuid))
    fixture.newClient.deleteDomainStub = .success(())
    fixture.expiryGate.releaseFirst()
    await waitUntil { fixture.records.isEmpty }
    await waitUntil { fixture.oldClient.closeCallCount == 1 }
    #expect(fixture.newClient.deleteDomainCallCount == 1)
    #expect(fixture.oldClient.deleteDomainCallCount == 1)
    #expect(posted.values == ["retry-expiry.com"])
  }

  @Test("Several in-flight calls close the old client once, after the last one")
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

    let status = Task { try await fixture.connection.checkStatus() }
    let domains = Task {
      try await fixture.connection.withClient { client in try await client.getDomains(from: .allow) }
    }
    let unblock = Task { try await fixture.coordinator.unblockDomain("multi.com", duration: nil) }
    await waitUntil {
      statusGate.waitingCount == 1 && domainsGate.waitingCount == 1 && addGate.waitingCount == 1
    }
    fixture.connection.replaceConnection(with: fixture.newClient)

    statusGate.releaseFirst()
    _ = try await status.value
    await settle()
    #expect(fixture.oldClient.closeCallCount == 0)

    domainsGate.releaseFirst()
    _ = try await domains.value
    await settle()
    #expect(fixture.oldClient.closeCallCount == 0)

    addGate.releaseFirst()
    #expect(try await unblock.value == .added)
    await waitUntil { fixture.oldClient.closeCallCount == 1 }
    await settle()
    #expect(fixture.oldClient.closeCallCount == 1)
    #expect(fixture.newClient.closeCallCount == 0)
  }

  @Test("A call queued behind the domain gate uses the new client")
  func queuedCallUsesNewClient() async throws {
    let fixture = Fixture()
    defer { fixture.expiryGate.releaseAll() }
    let first = Task { try await fixture.coordinator.unblockDomain("queued.com", duration: 300) }
    await waitUntil { fixture.expiryGate.waitingCount == 1 }
    let record = try #require(fixture.records.first)

    let getGate = CallGate()
    defer { getGate.releaseAll() }
    fixture.oldClient.getDomainHandler = { domain in
      await getGate.wait()
      return fixture.entry(for: domain, comment: record.uuid)
    }
    fixture.expiryGate.releaseFirst()
    await waitUntil { getGate.waitingCount == 1 }

    // The expiry cleanup holds the domain gate, so this call waits before it
    // takes a lease.
    let second = Task { try await fixture.coordinator.unblockDomain("queued.com", duration: nil) }
    await waitUntil { fixture.coordinator.domainWaiterCount(for: "queued.com") == 1 }
    #expect(fixture.oldClient.addDomainCallCount == 1, "the second call waits on the domain gate")

    fixture.newClient.addDomainStub = .success(.added)
    fixture.connection.replaceConnection(with: fixture.newClient)
    getGate.releaseFirst()
    #expect(try await first.value == .added)
    #expect(try await second.value == .added)
    #expect(fixture.oldClient.addDomainCallCount == 1)
    #expect(fixture.newClient.addDomainCallCount == 1)
    #expect(fixture.records.isEmpty)
    await waitUntil { fixture.oldClient.closeCallCount == 1 }
  }

  @Test("A swap leaves records and pending timers untouched")
  func swapLeavesRecordsAndTimersUntouched() async throws {
    let fixture = Fixture()
    defer { fixture.expiryGate.releaseAll() }
    fixture.oldClient.addDomainStub = .success(.added)
    try await fixture.coordinator.unblockDomain("keep.com", duration: 300)
    await waitUntil { fixture.expiryGate.waitingCount == 1 }
    let before = fixture.records
    #expect(before.count == 1)

    fixture.connection.replaceConnection(with: fixture.newClient)
    await settle()
    #expect(fixture.records == before)
    #expect(fixture.expiryGate.waitingCount == 1)
    #expect(fixture.newClient.addDomainCallCount == 0)
  }
}

import Foundation
import Testing

@testable import HoleberryCore

private final class ManagerSwapPostedDomains: @unchecked Sendable {
  var values: [String] = []
}

@MainActor
private final class ConnectionSwapManagerFixture {
  let suite: UserDefaults
  let storage: ConcreteConnectionStore
  let tempStore: ConcreteTempUnblockStore
  let factory: MockPiholeServiceFactory
  let oldHost: MockPiholeAPI
  let newHost: MockPiholeAPI
  let expiryGate: CallGate
  let retryGate: CallGate
  let notificationCenter: NotificationCenter
  let decorator: TemporaryUnblockPiholeServiceDecorator
  let manager: PiholeServerManager
  let server: ServerConfig

  init() {
    let suite = TestDefaults.makeSuite()
    self.suite = suite
    let storage = makeTestConnectionStore(sharedData: suite)
    self.storage = storage
    let tempStore = makeTestTempUnblockStore(suite: suite)
    self.tempStore = tempStore
    let oldHost = MockPiholeAPI(label: "Home", url: "http://old.local", version: .v6)
    self.oldHost = oldHost
    let newHost = MockPiholeAPI(id: oldHost.id, label: "Home", url: "http://old.local", version: .v6)
    self.newHost = newHost
    let expiryGate = CallGate()
    self.expiryGate = expiryGate
    let retryGate = CallGate()
    self.retryGate = retryGate
    let notificationCenter = NotificationCenter()
    self.notificationCenter = notificationCenter
    let decorator = TemporaryUnblockPiholeServiceDecorator(
      service: oldHost,
      storage: tempStore,
      notificationCenter: notificationCenter,
      retrySleep: { _ in await retryGate.wait() },
      sleep: { _ in await expiryGate.wait() },
      executionMode: .onDemand
    )
    self.decorator = decorator
    let factory = MockPiholeServiceFactory()
    self.factory = factory
    factory.buildServiceHandler = { _ in decorator }
    factory.buildClientHandler = { config in
      newHost.label = config.label
      newHost.url = config.url
      newHost.version = config.version
      return newHost
    }
    let server = ServerConfig(id: oldHost.id, label: "Home", icon: "star", url: oldHost.url, version: .v6)
    self.server = server
    storage.saveServers([server])
    try? storage.saveCredential("secret", for: oldHost.id)
    self.manager = PiholeServerManager(
      connectionStore: storage,
      serviceFactory: factory,
      versionDetector: MockPiholeVersionDetector(),
      urlSessionFactory: MockURLSessionFactory(),
      executionMode: .onDemand
    )
  }

  var records: [TempUnblockRecord] {
    tempStore.loadTemporaryUnblocks(for: oldHost.id)
  }

  func entry(for domain: String, comment: String) -> DomainEntry {
    DomainEntry(id: 1, domain: domain, type: 0, comment: comment, enabled: true)
  }

  func observeExpiry(_ posted: ManagerSwapPostedDomains) -> any NSObjectProtocol {
    notificationCenter.addObserver(forName: .domainUnblockExpired, object: nil, queue: nil) { notification in
      if let domain = notification.userInfo?["domain"] as? String {
        posted.values.append(domain)
      }
    }
  }
}

@MainActor
@Suite("PiholeServerManager connection swap")
struct PiholeServerManagerConnectionSwapTests {
  @Test("A URL edit swaps the client and keeps the decorator")
  func urlEditSwapsClient() async {
    let fixture = ConnectionSwapManagerFixture()
    let builds = fixture.factory.buildServiceCallCount
    #expect(builds == 1)

    #expect(
      fixture.manager.updateServer(
        id: fixture.server.id, label: "Home", url: "http://new.local", credential: nil))

    #expect(fixture.factory.buildServiceCallCount == builds)
    #expect(fixture.factory.buildClientCallCount == 1)
    #expect(fixture.factory.buildClientLastConfig?.url == "http://new.local")
    #expect(fixture.factory.buildClientLastCredential == "secret")
    await waitUntil { fixture.oldHost.closeCallCount == 1 }
    await settle()
    #expect(fixture.oldHost.closeCallCount == 1)
    #expect(fixture.newHost.closeCallCount == 0)
    #expect(fixture.manager.servers.first?.url == "http://new.local")

    let result = await fixture.manager.checkServer(id: fixture.server.id)
    #expect(result == .success(.enabled))
    #expect(fixture.newHost.checkStatusCallCount == 1)
    #expect(fixture.oldHost.checkStatusCallCount == 0)
  }

  @Test("A credential-only edit swaps the client")
  func credentialEditSwapsClient() async {
    let fixture = ConnectionSwapManagerFixture()
    let builds = fixture.factory.buildServiceCallCount

    #expect(
      fixture.manager.updateServer(
        id: fixture.server.id, label: nil, url: fixture.server.url, credential: "new-secret"))

    #expect(fixture.factory.buildServiceCallCount == builds)
    #expect(fixture.factory.buildClientCallCount == 1)
    #expect(fixture.factory.buildClientLastCredential == "new-secret")
    await waitUntil { fixture.oldHost.closeCallCount == 1 }

    let result = await fixture.manager.checkServer(id: fixture.server.id)
    #expect(result == .success(.enabled))
    #expect(fixture.newHost.checkStatusCallCount == 1)
    #expect(fixture.oldHost.checkStatusCallCount == 0)
    #expect((try? fixture.storage.readCredential(for: fixture.server.id)) == "new-secret")
  }

  @Test("A label or icon edit keeps the connection")
  func labelOrIconEditKeepsConnection() async {
    let fixture = ConnectionSwapManagerFixture()

    #expect(
      fixture.manager.updateServer(
        id: fixture.server.id, label: "Renamed", icon: "moon", url: fixture.server.url, credential: nil))

    await settle()
    #expect(fixture.factory.buildClientCallCount == 0)
    #expect(fixture.factory.buildServiceCallCount == 1)
    #expect(fixture.oldHost.closeCallCount == 0)
    #expect(fixture.manager.servers.first?.label == "Renamed")
    #expect(fixture.manager.servers.first?.icon == "moon")
  }

  @Test("An edit keeps a pending timer that then expires through the new client")
  func editKeepsPendingTimer() async throws {
    let fixture = ConnectionSwapManagerFixture()
    let posted = ManagerSwapPostedDomains()
    let token = fixture.observeExpiry(posted)
    defer { fixture.notificationCenter.removeObserver(token) }
    defer { fixture.expiryGate.releaseAll() }
    fixture.oldHost.addDomainStub = .success(.added)

    let outcomes = try await fixture.manager.unblock(domain: "timer.com", duration: 300)
    #expect(outcomes[fixture.server.id] == .added)
    let record = try #require(fixture.records.first)
    await waitUntil { fixture.expiryGate.waitingCount == 1 }

    fixture.newHost.getDomainStub = .success(fixture.entry(for: record.domain, comment: record.uuid))
    fixture.newHost.deleteDomainStub = .success(())
    #expect(
      fixture.manager.updateServer(
        id: fixture.server.id, label: nil, url: "http://new.local", credential: nil))
    await waitUntil { fixture.oldHost.closeCallCount == 1 }

    fixture.expiryGate.releaseFirst()
    await waitUntil { fixture.records.isEmpty }
    await settle()
    #expect(fixture.newHost.deleteDomainCallCount == 1)
    #expect(fixture.oldHost.deleteDomainCallCount == 0)
    #expect(posted.values == ["timer.com"])
    #expect(fixture.records.isEmpty)
  }

  @Test("An edit during an unblock finishes the unblock on the old client")
  func editDuringUnblock() async throws {
    let fixture = ConnectionSwapManagerFixture()
    let addGate = CallGate()
    defer { addGate.releaseAll() }
    defer { fixture.expiryGate.releaseAll() }
    fixture.oldHost.addDomainHandler = { _, _, _ in
      await addGate.wait()
      return .added
    }

    let unblock = Task { try await fixture.manager.unblock(domain: "flight.com", duration: 300) }
    await waitUntil { addGate.waitingCount == 1 }
    #expect(
      fixture.manager.updateServer(
        id: fixture.server.id, label: nil, url: "http://new.local", credential: nil))
    addGate.releaseFirst()

    let outcomes = try await unblock.value
    #expect(outcomes[fixture.server.id] == .added)
    #expect(fixture.oldHost.addDomainCallCount == 1)
    #expect(fixture.newHost.addDomainCallCount == 0)
    await waitUntil { fixture.oldHost.closeCallCount == 1 }
    let record = try #require(fixture.records.first)
    await waitUntil { fixture.expiryGate.waitingCount == 1 }

    fixture.newHost.getDomainStub = .success(fixture.entry(for: record.domain, comment: record.uuid))
    fixture.newHost.deleteDomainStub = .success(())
    fixture.expiryGate.releaseFirst()
    await waitUntil { fixture.records.isEmpty }
    #expect(fixture.newHost.deleteDomainCallCount == 1)
    #expect(fixture.oldHost.deleteDomainCallCount == 0)
  }

  @Test("A failed client build leaves the old connection in place")
  func failedBuildKeepsOldConnection() async {
    let fixture = ConnectionSwapManagerFixture()
    fixture.factory.buildClientError = PiholeError.network("down")

    #expect(
      fixture.manager.updateServer(
        id: fixture.server.id, label: nil, url: "http://new.local", credential: nil))

    #expect(fixture.factory.buildClientCallCount == 1)
    await settle()
    #expect(fixture.oldHost.closeCallCount == 0)
    #expect(fixture.newHost.checkStatusCallCount == 0)

    let result = await fixture.manager.checkServer(id: fixture.server.id)
    #expect(result == .success(.enabled))
    #expect(fixture.oldHost.checkStatusCallCount == 1)
  }

  @Test("verifyCredential uses a bare client and leaves records and timers alone")
  func verifyCredentialUsesBareClient() async throws {
    let fixture = ConnectionSwapManagerFixture()
    defer {
      fixture.expiryGate.releaseAll()
      fixture.retryGate.releaseAll()
    }
    fixture.oldHost.addDomainStub = .success(.added)
    let outcomes = try await fixture.manager.unblock(domain: "probe.com", duration: 300)
    #expect(outcomes[fixture.server.id] == .added)
    await waitUntil { fixture.expiryGate.waitingCount == 1 }
    let before = fixture.records
    let builds = fixture.factory.buildServiceCallCount

    // Each probe gets its own client: reusing a closed one would hide a missing
    // per-build construction and conflate the call counts below.
    let firstProbe = fixture.newHost
    let secondProbe = MockPiholeAPI(
      id: fixture.oldHost.id, label: "Home", url: "http://old.local", version: .v6)
    var probeBuilds = 0
    fixture.factory.buildClientHandler = { config in
      probeBuilds += 1
      let probe = probeBuilds == 1 ? firstProbe : secondProbe
      probe.label = config.label
      probe.url = config.url
      probe.version = config.version
      return probe
    }

    let passwordless = try await fixture.manager.verifyCredential(
      id: fixture.server.id, credential: "fresh")
    #expect(passwordless == false)
    #expect(fixture.factory.buildClientCallCount == 1)
    #expect(fixture.factory.buildServiceCallCount == builds)
    #expect(fixture.factory.buildClientLastCredential == "fresh")
    #expect(firstProbe.checkStatusCallCount == 1)
    #expect(firstProbe.closeCallCount == 1)
    #expect(secondProbe.checkStatusCallCount == 0)
    #expect(secondProbe.closeCallCount == 0)

    secondProbe.checkStatusStub = .failure(PiholeError.invalidCredentials)
    await #expect(throws: PiholeError.invalidCredentials) {
      _ = try await fixture.manager.verifyCredential(id: fixture.server.id, credential: "wrong")
    }
    #expect(fixture.factory.buildClientCallCount == 2)
    #expect(fixture.factory.buildServiceCallCount == builds)
    #expect(firstProbe.checkStatusCallCount == 1, "the first probe must not be reused")
    #expect(firstProbe.closeCallCount == 1, "the first probe must not be closed again")
    #expect(secondProbe.checkStatusCallCount == 1)
    #expect(secondProbe.closeCallCount == 1)

    #expect(fixture.records == before)
    #expect(fixture.records.count == 1)
    #expect(fixture.expiryGate.waitingCount == 1)
    #expect(fixture.oldHost.closeCallCount == 0)
  }

  @Test("deleteServer during an in-flight call closes the client once")
  func deleteDuringInFlightCall() async {
    let fixture = ConnectionSwapManagerFixture()
    let gate = CallGate()
    defer { gate.releaseAll() }
    fixture.oldHost.checkStatusHandler = {
      await gate.wait()
      return .enabled
    }

    let read = Task { await fixture.manager.checkServer(id: fixture.server.id) }
    await waitUntil { gate.waitingCount == 1 }
    #expect(fixture.manager.deleteServer(id: fixture.server.id))
    await waitUntil { fixture.oldHost.closeCallCount == 1 }

    gate.releaseFirst()
    _ = await read.value
    await settle()
    #expect(fixture.oldHost.closeCallCount == 1)
    #expect(fixture.newHost.closeCallCount == 0)
  }
}

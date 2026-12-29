import Defaults
import Foundation
import HoleberryCoreTestSupport
import Testing

@testable import HoleberryCore

@MainActor
@Suite("DomainUnblockService")
struct DomainUnblockServiceTests {
  private let mockService1 = MockPiholeAPI(
    id: UUID(), url: "http://a.local", version: .v6)
  private let mockService2 = MockPiholeAPI(
    id: UUID(), url: "http://b.local", version: .v6)
  private let mockClientFactory = MockDNSClientFactory()
  private let storage = MockConnectionStore()
  private let tempStore = MockTempUnblockStore()
  private let sleepGate = CallGate()

  private func makeStack(start: Bool = true) -> ServerStack {
    let stack = makeServerStack(
      connections: storage,
      clientFactory: mockClientFactory,
      tempUnblockStore: tempStore,
      unblockRetrySleep: { _ in },
      unblockSleep: { _ in try await sleepGate.waitCancellable() },
      start: false
    )
    if start {
      stack.lifecycle.start()
    }
    return stack
  }

  /// Cancels parked expiry sleeps so they do not outlive the test.
  private func stopAllCoordinators(in registry: ServerRegistry) async {
    for handle in registry.removeAllHandles() {
      handle.unblocks.stop()
    }
    await settle()
  }

  /// Creates a started stack backed by both mock services.
  private func makeStackWithTwoServers() -> ServerStack {
    storage.servers = [
      ServerConfig(id: mockService1.id, label: "Server A", url: "http://a.local", version: .v6),
      ServerConfig(id: mockService2.id, label: "Server B", url: "http://b.local", version: .v6)
    ]
    mockClientFactory.buildClientHandler = { config in
      config.id == self.mockService1.id ? self.mockService1 : self.mockService2
    }
    return makeStack()
  }

  @Test("A one-server unblock writes to that server only")
  func oneServerUnblockWritesToThatServerOnly() async {
    let stack = makeStackWithTwoServers()

    let results = await stack.unblocks.unblock(
      domain: "example.com", duration: 60, scope: .server(mockService1.id))

    #expect(Array(results.keys) == [mockService1.id])
    #expect(mockService1.addDomainCallCount == 1)
    #expect(mockService2.addDomainCallCount == 0)
    await stopAllCoordinators(in: stack.registry)
  }

  @Test("The service writes domains exactly as given", arguments: ["www.example.com", "example.com"])
  func unblockWritesDomainExactly(domain: String) async {
    let stack = makeStackWithTwoServers()
    _ = await stack.unblocks.unblock(domain: domain, duration: 60, scope: .all)
    #expect(mockService1.addDomainLastDomain == domain)
    #expect(mockService2.addDomainLastDomain == domain)
    #expect(tempStore.temporaryUnblocks[mockService1.id]?.first?.durationSeconds == 60)
    #expect(mockService1.addDomainCallCount == 1)
    #expect(mockService2.addDomainCallCount == 1)
    await stopAllCoordinators(in: stack.registry)
  }

  @Test("Multi-server workflows preserve additions and no-ops", arguments: [true, false])
  func mixedDomainOutcomes(permanent: Bool) async {
    mockService2.addDomainStub = .success(.alreadyPresent)
    mockService2.getDomainStub = .success(
      DomainEntry(id: 1, domain: "example.com", type: 0, comment: nil, enabled: false))
    let stack = makeStackWithTwoServers()
    let duration: TimeInterval? = permanent ? nil : 60
    let outcomes = await stack.unblocks.unblock(domain: "example.com", duration: duration, scope: .all)
    #expect(outcomes[mockService1.id] == .success(.added))
    #expect(outcomes[mockService2.id] == .success(.alreadyPresent(enabled: false)))
    #expect(mockService1.addDomainLastDomain == "example.com")
    #expect(mockService2.addDomainLastDomain == "example.com")
    if permanent {
      #expect(tempStore.temporaryUnblocks[mockService1.id]?.isEmpty ?? true)
    } else {
      #expect(tempStore.temporaryUnblocks[mockService1.id]?.first?.durationSeconds == 60)
    }
    #expect(mockService1.addDomainCallCount == 1)
    #expect(mockService2.addDomainCallCount == 1)
    await stopAllCoordinators(in: stack.registry)
  }

  @Test("A run of only no-ops returns no additions")
  func allExistingEntries() async {
    for service in [mockService1, mockService2] {
      service.addDomainStub = .success(.alreadyPresent)
    }
    let stack = makeStackWithTwoServers()
    let outcomes = await stack.unblocks.unblock(domain: "example.com", duration: 60, scope: .all)
    #expect(outcomes.count == 2)
    #expect(outcomes.values.allSatisfy { $0 == .success(.alreadyPresent(enabled: nil)) })
    await stopAllCoordinators(in: stack.registry)
  }

  @Test("Managed failures preserve other server outcomes without manager retries", arguments: [true, false])
  func partialManagedFailure(permanent: Bool) async {
    let record = TempUnblockRecord(
      domain: "example.com", uuid: "uuid-partial", startDateUTC: Date(), durationSeconds: 60)
    tempStore.temporaryUnblocks[mockService1.id] = [record]
    mockService1.getDomainsStub = .success([
      DomainEntry(
        id: 1, domain: "example.com", type: 0, comment: record.uuid, enabled: true)
    ])
    mockService1.getDomainStub = .success(
      DomainEntry(id: 1, domain: "example.com", type: 0, comment: record.uuid, enabled: true))
    mockService1.addDomainStub = .success(.alreadyPresent)
    mockService2.addDomainStub = .failure(ServerError.invalidCredentials)
    let stack = makeStackWithTwoServers()
    stack.unblocks.start()
    await waitUntil { mockService1.getDomainsCallCount == 1 }
    let duration: TimeInterval? = permanent ? nil : 60
    let outcomes = await stack.unblocks.unblock(domain: "example.com", duration: duration, scope: .all)
    #expect(outcomes.count == 2)
    #expect(outcomes[mockService1.id] == .success(permanent ? .promoted : .renewed))
    #expect(outcomes[mockService2.id] == .failure(.invalidCredentials))
    #expect(mockService1.addDomainCallCount == 1)
    #expect(mockService2.addDomainCallCount == 1)
    await stopAllCoordinators(in: stack.registry)
  }

  @Test("unblock with no configured servers returns no results", arguments: [true, false])
  func unblockWithNoServersReturnsEmpty(permanent: Bool) async {
    let stack = makeStack()
    let duration: TimeInterval? = permanent ? nil : 60

    let results = await stack.unblocks.unblock(domain: "example.com", duration: duration, scope: .all)

    #expect(results.isEmpty)
    await stopAllCoordinators(in: stack.registry)
  }

  // MARK: - Exact hostname

  @Test("Exact-hostname unblock keeps the www prefix")
  func unblockKeepsWWW() async {
    let stack = makeStackWithTwoServers()

    let outcomes = await stack.unblocks.unblock(domain: "www.example.com", duration: 60, scope: .all)

    #expect(outcomes[mockService1.id] == .success(.added))
    #expect(outcomes[mockService2.id] == .success(.added))
    #expect(mockService1.addDomainLastDomain == "www.example.com")
    #expect(mockService2.addDomainLastDomain == "www.example.com")
    await stopAllCoordinators(in: stack.registry)
  }

  @Test("Exact-hostname unblock keeps per-server failures")
  func unblockKeepsPerServerFailures() async {
    mockService2.addDomainStub = .failure(ServerError.invalidCredentials)
    let stack = makeStackWithTwoServers()

    let outcomes = await stack.unblocks.unblock(domain: "example.com", duration: 60, scope: .all)

    #expect(outcomes[mockService1.id] == .success(.added))
    #expect(outcomes[mockService2.id] == .failure(.invalidCredentials))
    await stopAllCoordinators(in: stack.registry)
  }

  @Test("A nil duration writes a permanent allow entry and saves no record")
  func nilDurationIsPermanent() async {
    let stack = makeStackWithTwoServers()

    let outcomes = await stack.unblocks.unblock(domain: "example.com", duration: nil, scope: .all)

    #expect(outcomes[mockService1.id] == .success(.added))
    #expect(outcomes[mockService2.id] == .success(.added))
    #expect(tempStore.temporaryUnblocks[mockService1.id]?.isEmpty ?? true)
    #expect(tempStore.temporaryUnblocks[mockService2.id]?.isEmpty ?? true)
    #expect(!stack.unblocks.ownsTemporaryUnblock(hostname: "example.com"))
    await stopAllCoordinators(in: stack.registry)
  }

  @Test("Temporary-unblock ownership matches the exact hostname")
  func ownsTemporaryUnblockMatchesExactHostname() async {
    let stack = makeStackWithTwoServers()
    #expect(!stack.unblocks.ownsTemporaryUnblock(hostname: "example.com"), "A new stack owns nothing")

    _ = await stack.unblocks.unblock(domain: "example.com", duration: 60, scope: .all)

    #expect(stack.unblocks.ownsTemporaryUnblock(hostname: "example.com"))
    #expect(stack.unblocks.ownsTemporaryUnblock(hostname: "EXAMPLE.com"))
    #expect(!stack.unblocks.ownsTemporaryUnblock(hostname: "www.example.com"))
    await stopAllCoordinators(in: stack.registry)
  }

  // MARK: - Fan-out guard

  /// Separate instances control mutation backoff, expiry, and completion independently.
  @MainActor
  private final class Gate {
    private var waiting: [UUID: CheckedContinuation<Void, any Error>] = [:]
    var waitingCount: Int { waiting.count }

    func wait() async throws {
      let id = UUID()
      try await withTaskCancellationHandler {
        try Task.checkCancellation()
        try await withCheckedThrowingContinuation { waiting[id] = $0 }
      } onCancel: {
        Task { @MainActor in
          self.waiting.removeValue(forKey: id)?.resume(throwing: CancellationError())
        }
      }
    }

    func release() {
      let continuations = Array(waiting.values)
      waiting.removeAll()
      for continuation in continuations { continuation.resume() }
    }

    func cancel() {
      let continuations = Array(waiting.values)
      waiting.removeAll()
      for continuation in continuations { continuation.resume(throwing: CancellationError()) }
    }
  }

  enum Completion: CaseIterable {
    case success
    case failure
    case cancellation
  }

  private func makeDirectStack(
    services: [MockPiholeAPI],
    store: MockTempUnblockStore,
    retrySleep: @escaping @Sendable (Duration) async throws -> Void = { _ in },
    sleep: @escaping (TimeInterval) async throws -> Void = { _ in }
  ) -> DirectStack {
    let registry = ServerRegistry()
    var handles: [UUID: ServerHandle] = [:]
    for service in services {
      let connection = ServerConnection(client: service)
      handles[service.id] = ServerHandle(
        connection: connection,
        unblocks: DomainUnblockCoordinator(
          serverID: service.id,
          connection: connection,
          store: store,
          policy: ConcreteDomainUnblockPolicyFactory().makePolicy(for: .pihole(service.version)),
          retrySleep: retrySleep,
          sleep: sleep
        ))
    }
    registry.replaceAll(
      services.map { ServerConfig(id: $0.id, url: $0.url, version: $0.version) },
      handles: handles
    )
    return DirectStack(service: DomainUnblockService(registry: registry), registry: registry)
  }

  private struct DirectStack {
    let service: DomainUnblockService
    let registry: ServerRegistry
  }

  @Test(
    "The manager guard spans managed retry and persistence, then releases",
    .timeLimit(.minutes(1)),
    arguments: Completion.allCases
  )
  func guardDuringManagedRetry(completion: Completion) async throws {
    let raw = MockPiholeAPI()
    let store = MockTempUnblockStore()
    let backoff = Gate()
    let expiry = Gate()
    let persistence = CallGate()
    defer {
      backoff.cancel()
      expiry.cancel()
      persistence.releaseAll()
    }
    raw.addDomainStub = .failure(ServerError.network("response lost"))
    var addAttempts = 0
    raw.addDomainStubQueue = []
    raw.addDomainHandler = { _, _, _ in
      addAttempts += 1
      if addAttempts == 1 { throw ServerError.network("response lost") }
      await persistence.wait()
      return .added
    }
    let stack = makeDirectStack(
      services: [raw],
      store: store,
      retrySleep: { _ in try await backoff.wait() },
      sleep: { _ in try await expiry.wait() }
    )
    let first = Task {
      await stack.service.unblock(domain: "example.com", duration: 60, scope: .all)
    }
    await waitUntil { backoff.waitingCount == 1 }

    #expect(
      await stack.service.unblock(
        domain: "EXAMPLE.COM", duration: 300, scope: .all)[raw.id] == .success(.inProgress))
    #expect(
      await stack.service.unblock(
        domain: "Example.com", duration: nil, scope: .all)[raw.id] == .success(.inProgress))
    #expect(raw.addDomainCallCount == 1)

    switch completion {
    case .success:
      backoff.release()
      await waitUntil { persistence.waitingCount == 1 }
      #expect(raw.addDomainCallCount == 2)
      #expect(
        await stack.service.unblock(
          domain: "example.com", duration: 60, scope: .all)[raw.id] == .success(.inProgress))
      persistence.releaseAll()
      #expect(await first.value[raw.id] == .success(.added))
      #expect(store.temporaryUnblocks[raw.id]?.count == 1)
    case .failure:
      raw.addDomainHandler = { _, _, _ in
        addAttempts += 1
        throw ServerError.network("response lost")
      }
      backoff.release()
      await waitUntil { raw.addDomainCallCount == 2 && backoff.waitingCount == 1 }
      backoff.release()
      let results = await first.value
      #expect(results[raw.id] == .failure(.network("response lost")))
      #expect(raw.addDomainCallCount == 3)
    case .cancellation:
      first.cancel()
      let results = await first.value
      guard case .failure? = results[raw.id] else {
        Issue.record("Cancellation must surface as a per-server failure")
        return
      }
      #expect(raw.addDomainCallCount == 1, "Cancellation during mutation backoff must prevent another insert")
    }

    raw.addDomainHandler = nil
    raw.addDomainStub = .success(.added)
    #expect(await stack.service.unblock(domain: "example.com", duration: 300, scope: .all)[raw.id] == .success(.added))
    #expect(store.temporaryUnblocks[raw.id]?.count == 1)
    await stopAllCoordinators(in: stack.registry)
  }

  @Test("A busy server does not suppress an unblock on another server")
  func independentServers() async throws {
    let busy = MockPiholeAPI()
    let available = MockPiholeAPI()
    let store = MockTempUnblockStore()
    let gate = CallGate()
    defer { gate.releaseAll() }
    busy.addDomainHandler = { _, _, _ in
      if busy.addDomainCallCount == 1 {
        await gate.wait()
      }
      return .added
    }
    let busyConnection = ServerConnection(client: busy)
    let busyHandle = ServerHandle(
      connection: busyConnection,
      unblocks: DomainUnblockCoordinator(
        serverID: busy.id,
        connection: busyConnection,
        store: store,
        policy: ConcreteDomainUnblockPolicyFactory().makePolicy(for: .pihole(busy.version))))
    let configs = [
      ServerConfig(id: busy.id, url: busy.url, version: busy.version),
      ServerConfig(id: available.id, url: available.url, version: available.version)
    ]
    // The first fan-out sees only the busy server, like the old registry swap.
    let scopedRegistry = ServerRegistry()
    scopedRegistry.replaceAll([configs[0]], handles: [busy.id: busyHandle])
    let scopedService = DomainUnblockService(registry: scopedRegistry)

    let first = Task { await scopedService.unblock(domain: "example.com", duration: 60, scope: .all) }
    await waitUntil { gate.waitingCount == 1 }

    let availableConnection = ServerConnection(client: available)
    scopedRegistry.replaceAll(
      configs,
      handles: [
        busy.id: busyHandle,
        available.id: ServerHandle(
          connection: availableConnection,
          unblocks: DomainUnblockCoordinator(
            serverID: available.id,
            connection: availableConnection,
            store: store,
            policy: ConcreteDomainUnblockPolicyFactory().makePolicy(for: .pihole(available.version))))
      ]
    )
    let duplicate = await scopedService.unblock(domain: "example.com", duration: 60, scope: .all)
    #expect(duplicate[busy.id] == .success(.inProgress))
    #expect(duplicate[available.id] == .success(.added))
    #expect(busy.addDomainCallCount == 1)
    #expect(available.addDomainCallCount == 1)
    gate.releaseAll()
    _ = await first.value
    await stopAllCoordinators(in: scopedRegistry)
  }

  @Test("Managed unblocks on two servers generate independent ownership tokens")
  func independentServerTokens() async throws {
    let rawServices = [MockPiholeAPI(), MockPiholeAPI()]
    let store = MockTempUnblockStore()
    let expiry = Gate()
    defer { expiry.cancel() }
    let stack = makeDirectStack(
      services: rawServices,
      store: store,
      sleep: { _ in try await expiry.wait() }
    )
    let outcomes = await stack.service.unblock(domain: "example.com", duration: 60, scope: .all)
    #expect(outcomes.count == 2)
    #expect(outcomes.values.allSatisfy { $0 == .success(.added) })
    let firstToken = try #require(rawServices[0].addDomainLastComment)
    let secondToken = try #require(rawServices[1].addDomainLastComment)
    #expect(firstToken != secondToken)
    for raw in rawServices {
      #expect(raw.addDomainCallCount == 1)
      #expect(store.temporaryUnblocks[raw.id]?.first?.uuid == raw.addDomainLastComment)
    }
    await stopAllCoordinators(in: stack.registry)
  }
}

@MainActor
@Suite("MockDomainUnblocking")
struct MockDomainUnblockingTests {
  @Test func callsAndOwnershipTracking() async {
    let mock = MockDomainUnblocking()
    let serverID = UUID()
    let expected: [UUID: Result<DomainUnblockOutcome, ServerError>] = [serverID: .success(.added)]
    mock.unblockStub = expected
    mock.ownedHostnames = ["example.com"]

    let result = await mock.unblock(domain: "www.example.com", duration: nil, scope: .all)

    #expect(result == expected)
    #expect(mock.unblockCallCount == 1)
    #expect(mock.unblockCalls == [UnblockCall(domain: "www.example.com", duration: nil, scope: .all)])
    #expect(mock.unblockLastArgs?.domain == "www.example.com")
    #expect(mock.unblockLastArgs?.duration == nil)
    #expect(mock.ownsTemporaryUnblock(hostname: "example.com"))
    #expect(!mock.ownsTemporaryUnblock(hostname: "www.example.com"))
    #expect(mock.ownsTemporaryUnblockCallCount == 2)
  }

  @Test func handlerOverridesStub() async {
    let mock = MockDomainUnblocking()
    let serverID = UUID()
    let expected: [UUID: Result<DomainUnblockOutcome, ServerError>] = [serverID: .failure(.unauthorized)]
    mock.unblockHandler = { domain, duration in
      #expect(domain == "example.com")
      #expect(duration == 60)
      return expected
    }

    let result = await mock.unblock(domain: "example.com", duration: 60, scope: .all)

    #expect(result == expected)
    #expect(mock.unblockCallCount == 1)
    #expect(mock.unblockCalls == [UnblockCall(domain: "example.com", duration: 60, scope: .all)])
  }
}

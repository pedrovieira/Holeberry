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

  @Test("unblock normalizes domains before the managed call", arguments: ["www.example.com", "example.com"])
  func unblockDomainNormalization(domain: String) async throws {
    let stack = makeStackWithTwoServers()
    _ = try await stack.unblocks.unblock(domain: domain, duration: 60)
    #expect(mockService1.addDomainLastDomain == "example.com")
    #expect(mockService2.addDomainLastDomain == "example.com")
    #expect(tempStore.temporaryUnblocks[mockService1.id]?.first?.durationSeconds == 60)
    #expect(mockService1.addDomainCallCount == 1)
    #expect(mockService2.addDomainCallCount == 1)
    await stopAllCoordinators(in: stack.registry)
  }

  @Test("Multi-server workflows preserve additions and no-ops", arguments: [true, false])
  func mixedDomainOutcomes(permanent: Bool) async throws {
    mockService2.addDomainStub = .success(.alreadyPresent)
    mockService2.getDomainStub = .success(
      DomainEntry(id: 1, domain: "example.com", type: 0, comment: nil, enabled: false))
    let stack = makeStackWithTwoServers()
    let outcomes: [UUID: DomainUnblockOutcome]
    if permanent {
      outcomes = await stack.unblocks.addToAllowlist(domain: "www.example.com")
    } else {
      outcomes = try await stack.unblocks.unblock(domain: "www.example.com", duration: 60)
    }
    #expect(outcomes[mockService1.id] == .added)
    #expect(outcomes[mockService2.id] == .alreadyPresent(enabled: false))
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
  func allExistingEntries() async throws {
    for service in [mockService1, mockService2] {
      service.addDomainStub = .success(.alreadyPresent)
    }
    let stack = makeStackWithTwoServers()
    let outcomes = try await stack.unblocks.unblock(domain: "example.com", duration: 60)
    #expect(outcomes.count == 2)
    #expect(outcomes.values.allSatisfy { $0 == .alreadyPresent(enabled: nil) })
    await stopAllCoordinators(in: stack.registry)
  }

  @Test("Managed failures preserve other server outcomes without manager retries", arguments: [true, false])
  func partialManagedFailure(permanent: Bool) async throws {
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
    let outcomes: [UUID: DomainUnblockOutcome]
    if permanent {
      outcomes = await stack.unblocks.addToAllowlist(domain: "example.com")
    } else {
      outcomes = try await stack.unblocks.unblock(domain: "example.com", duration: 60)
    }
    #expect(outcomes.count == 1)
    #expect(outcomes[mockService1.id] == (permanent ? .promoted : .renewed))
    #expect(mockService1.addDomainCallCount == 1)
    #expect(mockService2.addDomainCallCount == 1)
    await stopAllCoordinators(in: stack.registry)
  }

  @Test("unblock with no configured servers throws")
  func unblockWithNoServersThrows() async {
    let stack = makeStack()

    await #expect(throws: ServerError.unknown("No configured Pi-hole instance")) {
      try await stack.unblocks.unblock(domain: "example.com", duration: 60)
    }
    await stopAllCoordinators(in: stack.registry)
  }

  @Test("addToAllowlist with no configured servers returns no outcomes")
  func addToAllowlistWithNoServersReturnsEmpty() async {
    let stack = makeStack()

    let outcomes = await stack.unblocks.addToAllowlist(domain: "example.com")

    #expect(outcomes.isEmpty)
    await stopAllCoordinators(in: stack.registry)
  }

  @Test("unblock throws the first failure in saved order")
  func unblockThrowsFirstFailureInSavedOrder() async {
    let stack = makeStackWithTwoServers()
    mockService1.addDomainStub = .failure(ServerError.network("a"))
    mockService2.addDomainStub = .failure(ServerError.network("b"))

    for _ in 0..<20 {
      await #expect(throws: ServerError.network("a")) {
        try await stack.unblocks.unblock(domain: "example.com", duration: 60)
      }
    }
    await stopAllCoordinators(in: stack.registry)
  }

  // MARK: - Exact hostname

  @Test("Exact-hostname unblock keeps the www prefix")
  func unblockHostnameKeepsWWW() async {
    let stack = makeStackWithTwoServers()

    let outcomes = await stack.unblocks.unblockHostname("www.example.com", duration: 60)

    #expect(outcomes[mockService1.id] == .success(.added))
    #expect(outcomes[mockService2.id] == .success(.added))
    #expect(mockService1.addDomainLastDomain == "www.example.com")
    #expect(mockService2.addDomainLastDomain == "www.example.com")
    await stopAllCoordinators(in: stack.registry)
  }

  @Test("Exact-hostname unblock keeps per-server failures")
  func unblockHostnameKeepsPerServerFailures() async {
    mockService2.addDomainStub = .failure(ServerError.invalidCredentials)
    let stack = makeStackWithTwoServers()

    let outcomes = await stack.unblocks.unblockHostname("example.com", duration: 60)

    #expect(outcomes[mockService1.id] == .success(.added))
    #expect(outcomes[mockService2.id] == .failure(.invalidCredentials))
    await stopAllCoordinators(in: stack.registry)
  }

  @Test("A nil duration writes a permanent allow entry and saves no record")
  func unblockHostnameNilDurationIsPermanent() async {
    let stack = makeStackWithTwoServers()

    let outcomes = await stack.unblocks.unblockHostname("example.com", duration: nil)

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

    _ = await stack.unblocks.unblockHostname("example.com", duration: 60)

    #expect(stack.unblocks.ownsTemporaryUnblock(hostname: "example.com"))
    #expect(stack.unblocks.ownsTemporaryUnblock(hostname: "EXAMPLE.com"))
    #expect(!stack.unblocks.ownsTemporaryUnblock(hostname: "www.example.com"))
    await stopAllCoordinators(in: stack.registry)
  }

  @Test("The existing unblock path still strips www")
  func existingUnblockStillStripsWWW() async throws {
    let stack = makeStackWithTwoServers()

    let outcomes = try await stack.unblocks.unblock(domain: "www.example.com", duration: 60)

    #expect(outcomes[mockService1.id] == .added)
    #expect(outcomes[mockService2.id] == .added)
    #expect(mockService1.addDomainLastDomain == "example.com")
    #expect(mockService2.addDomainLastDomain == "example.com")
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
          policy: ConcreteDomainUnblockPolicyFactory().makePolicy(for: service.version),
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
      try await stack.service.unblock(domain: "example.com", duration: 60)
    }
    await waitUntil { backoff.waitingCount == 1 }

    #expect(try await stack.service.unblock(domain: "www.example.com", duration: 300)[raw.id] == .inProgress)
    #expect(await stack.service.addToAllowlist(domain: "EXAMPLE.COM")[raw.id] == .inProgress)
    #expect(raw.addDomainCallCount == 1)

    switch completion {
    case .success:
      backoff.release()
      await waitUntil { persistence.waitingCount == 1 }
      #expect(raw.addDomainCallCount == 2)
      #expect(try await stack.service.unblock(domain: "example.com", duration: 60)[raw.id] == .inProgress)
      persistence.releaseAll()
      #expect(try await first.value[raw.id] == .added)
      #expect(store.temporaryUnblocks[raw.id]?.count == 1)
    case .failure:
      raw.addDomainHandler = { _, _, _ in
        addAttempts += 1
        throw ServerError.network("response lost")
      }
      backoff.release()
      await waitUntil { raw.addDomainCallCount == 2 && backoff.waitingCount == 1 }
      backoff.release()
      await #expect(throws: ServerError.network("response lost")) { try await first.value }
      #expect(raw.addDomainCallCount == 3)
    case .cancellation:
      first.cancel()
      await #expect(throws: CancellationError.self) { try await first.value }
      #expect(raw.addDomainCallCount == 1, "Cancellation during mutation backoff must prevent another insert")
    }

    raw.addDomainHandler = nil
    raw.addDomainStub = .success(.added)
    #expect(try await stack.service.unblock(domain: "example.com", duration: 300)[raw.id] == .added)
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
        policy: ConcreteDomainUnblockPolicyFactory().makePolicy(for: busy.version)))
    let configs = [
      ServerConfig(id: busy.id, url: busy.url, version: busy.version),
      ServerConfig(id: available.id, url: available.url, version: available.version)
    ]
    // The first fan-out sees only the busy server, like the old registry swap.
    let scopedRegistry = ServerRegistry()
    scopedRegistry.replaceAll([configs[0]], handles: [busy.id: busyHandle])
    let scopedService = DomainUnblockService(registry: scopedRegistry)

    let first = Task { try await scopedService.unblock(domain: "example.com", duration: 60) }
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
            policy: ConcreteDomainUnblockPolicyFactory().makePolicy(for: available.version)))
      ]
    )
    let duplicate = try await scopedService.unblock(domain: "example.com", duration: 60)
    #expect(duplicate[busy.id] == .inProgress)
    #expect(duplicate[available.id] == .added)
    #expect(busy.addDomainCallCount == 1)
    #expect(available.addDomainCallCount == 1)
    gate.releaseAll()
    _ = try await first.value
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
    let outcomes = try await stack.service.unblock(domain: "example.com", duration: 60)
    #expect(outcomes.count == 2)
    #expect(outcomes.values.allSatisfy { $0 == .added })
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
  @Test func hostnameCallsAndOwnershipTracking() async {
    let mock = MockDomainUnblocking()
    let serverID = UUID()
    let expected: [UUID: Result<DomainUnblockOutcome, ServerError>] = [serverID: .success(.added)]
    mock.unblockHostnameStub = expected
    mock.ownedHostnames = ["example.com"]

    let result = await mock.unblockHostname("www.example.com", duration: 60)

    #expect(result == expected)
    #expect(mock.unblockHostnameCallCount == 1)
    #expect(mock.unblockHostnameCalls == [UnblockHostnameCall(hostname: "www.example.com", duration: 60)])
    #expect(mock.ownsTemporaryUnblock(hostname: "example.com"))
    #expect(!mock.ownsTemporaryUnblock(hostname: "www.example.com"))
    #expect(mock.ownsTemporaryUnblockCallCount == 2)
  }

  @Test func hostnameHandlerOverridesStub() async {
    let mock = MockDomainUnblocking()
    let serverID = UUID()
    let expected: [UUID: Result<DomainUnblockOutcome, ServerError>] = [serverID: .failure(.unauthorized)]
    mock.unblockHostnameHandler = { hostname, duration in
      #expect(hostname == "example.com")
      #expect(duration == nil)
      return expected
    }

    let result = await mock.unblockHostname("example.com", duration: nil)

    #expect(result == expected)
    #expect(mock.unblockHostnameCallCount == 1)
    #expect(mock.unblockHostnameCalls == [UnblockHostnameCall(hostname: "example.com", duration: nil)])
  }
}

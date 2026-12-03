import Foundation
import HoleberryCoreTestSupport
import Testing

@testable import HoleberryCore

@MainActor
@Suite("DomainUnblockService")
struct DomainUnblockServiceTests {
  private let mockService1 = MockPiholeService(
    id: UUID(), label: "Server A", url: "http://a.local", version: .v6)
  private let mockService2 = MockPiholeService(
    id: UUID(), label: "Server B", url: "http://b.local", version: .v6)
  private let mockServiceFactory = MockPiholeServiceFactory()
  private let storage = MockConnectionStore()

  /// Creates a started stack backed by both mock services.
  private func makeStackWithTwoServers() -> ServerStack {
    storage.servers = [
      ServerConfig(id: mockService1.id, label: "Server A", url: "http://a.local", version: .v6),
      ServerConfig(id: mockService2.id, label: "Server B", url: "http://b.local", version: .v6)
    ]
    mockServiceFactory.buildServiceHandler = { config in
      config.id == mockService1.id ? mockService1 : mockService2
    }
    return makeServerStack(connections: storage, serviceFactory: mockServiceFactory)
  }

  @Test("unblock normalizes domains before the managed call", arguments: ["www.example.com", "example.com"])
  func unblockDomainNormalization(domain: String) async throws {
    let stack = makeStackWithTwoServers()
    _ = try await stack.unblocks.unblock(domain: domain, duration: 60)
    #expect(mockService1.unblockDomainLastDomain == "example.com")
    #expect(mockService2.unblockDomainLastDomain == "example.com")
    #expect(mockService1.unblockDomainLastDuration == 60)
    #expect(mockService1.unblockDomainCallCount == 1)
    #expect(mockService2.unblockDomainCallCount == 1)
  }

  @Test("Multi-server workflows preserve additions and no-ops", arguments: [true, false])
  func mixedDomainOutcomes(permanent: Bool) async throws {
    mockService2.unblockDomainStub = .success(.alreadyPresent(enabled: false))
    let stack = makeStackWithTwoServers()
    let outcomes: [UUID: DomainUnblockOutcome]
    if permanent {
      outcomes = await stack.unblocks.addToAllowlist(domain: "www.example.com")
    } else {
      outcomes = try await stack.unblocks.unblock(domain: "www.example.com", duration: 60)
    }
    #expect(outcomes[mockService1.id] == .added)
    #expect(outcomes[mockService2.id] == .alreadyPresent(enabled: false))
    #expect(mockService1.unblockDomainLastDomain == "example.com")
    #expect(mockService2.unblockDomainLastDomain == "example.com")
    #expect(mockService1.unblockDomainLastDuration == (permanent ? nil : 60))
    #expect(mockService1.unblockDomainCallCount == 1)
    #expect(mockService2.unblockDomainCallCount == 1)
    #expect(mockService1.addDomainCallCount == 0)
  }

  @Test("A run of only no-ops returns no additions")
  func allExistingEntries() async throws {
    for service in [mockService1, mockService2] {
      service.unblockDomainStub = .success(.alreadyPresent(enabled: nil))
    }
    let stack = makeStackWithTwoServers()
    let outcomes = try await stack.unblocks.unblock(domain: "example.com", duration: 60)
    #expect(outcomes.count == 2)
    #expect(outcomes.values.allSatisfy { $0 == .alreadyPresent(enabled: nil) })
  }

  @Test("Managed failures preserve other server outcomes without manager retries", arguments: [true, false])
  func partialManagedFailure(permanent: Bool) async throws {
    mockService1.unblockDomainStub = .success(permanent ? .promoted : .renewed)
    mockService2.unblockDomainStub = .failure(PiholeError.network("offline"))
    let stack = makeStackWithTwoServers()
    let outcomes: [UUID: DomainUnblockOutcome]
    if permanent {
      outcomes = await stack.unblocks.addToAllowlist(domain: "example.com")
    } else {
      outcomes = try await stack.unblocks.unblock(domain: "example.com", duration: 60)
    }
    #expect(outcomes.count == 1)
    #expect(outcomes[mockService1.id] == (permanent ? .promoted : .renewed))
    #expect(mockService1.unblockDomainCallCount == 1)
    #expect(mockService2.unblockDomainCallCount == 1)
  }

  @Test("unblock with no configured servers throws")
  func unblockWithNoServersThrows() async {
    let stack = makeServerStack(connections: storage, serviceFactory: mockServiceFactory)

    await #expect(throws: PiholeError.unknown("No configured Pi-hole instance")) {
      try await stack.unblocks.unblock(domain: "example.com", duration: 60)
    }
  }

  @Test("addToAllowlist with no configured servers returns no outcomes")
  func addToAllowlistWithNoServersReturnsEmpty() async {
    let stack = makeServerStack(connections: storage, serviceFactory: mockServiceFactory)

    let outcomes = await stack.unblocks.addToAllowlist(domain: "example.com")

    #expect(outcomes.isEmpty)
  }

  @Test("unblock throws the first failure in saved order")
  func unblockThrowsFirstFailureInSavedOrder() async {
    let stack = makeStackWithTwoServers()
    mockService1.unblockDomainStub = .failure(PiholeError.network("a"))
    mockService2.unblockDomainStub = .failure(PiholeError.network("b"))

    for _ in 0..<20 {
      await #expect(throws: PiholeError.network("a")) {
        try await stack.unblocks.unblock(domain: "example.com", duration: 60)
      }
    }
  }
}

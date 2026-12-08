import Foundation
import HoleberryCoreTestSupport
import Testing

@testable import HoleberryCore

@MainActor
@Suite("DomainQueryHistoryFanout")
struct DomainQueryHistoryFanoutTests {
  private let interval = DateInterval(start: Date(timeIntervalSince1970: 1000.25), duration: 900)
  private let serviceA = MockPiholeAPI(id: UUID(), url: "http://a.local", version: .v6)
  private let serviceB = MockPiholeAPI(id: UUID(), url: "http://b.local", version: .v6)
  private let factory = MockDNSClientFactory()
  private let storage = MockConnectionStore()

  /// Creates a started stack backed by both mock services.
  private func makeStackWithTwoServers() -> ServerStack {
    makeStack(configs: [
      ServerConfig(id: serviceA.id, label: "Server A", url: "http://a.local", version: .v6),
      ServerConfig(id: serviceB.id, label: "Server B", url: "http://b.local", version: .v6)
    ])
  }

  private func makeStack(configs: [ServerConfig]) -> ServerStack {
    storage.servers = configs
    factory.buildClientHandler = { config in
      config.id == self.serviceA.id ? self.serviceA : self.serviceB
    }
    return makeServerStack(connections: storage, clientFactory: factory)
  }

  @Test func oneRequestPerServerForTwoDomains() async {
    let domains = ["example.com", "www.example.com"]
    let stack = makeStackWithTwoServers()

    _ = await stack.operations.getDomainQueryHistory(
      domains: domains, forClientIP: "192.168.1.50", interval: interval)

    #expect(serviceA.getDomainQueryHistoryCallCount == 1)
    #expect(serviceB.getDomainQueryHistoryCallCount == 1)
    #expect(serviceA.getDomainQueryHistoryLastArgs?.domains == domains)
    #expect(serviceB.getDomainQueryHistoryLastArgs?.domains == domains)
    #expect(serviceA.getDomainQueryHistoryLastArgs?.forClientIP == "192.168.1.50")
    #expect(serviceA.getDomainQueryHistoryLastArgs?.interval == interval)
  }

  @Test func perServerFailureIsKeptForEveryDomain() async {
    let domains = ["example.com", "www.example.com"]
    serviceA.getDomainQueryHistoryStub = .success([
      "example.com": history("example.com"),
      "www.example.com": history("www.example.com")
    ])
    serviceB.getDomainQueryHistoryStub = .failure(ServerError.unauthorized)
    let stack = makeStackWithTwoServers()

    let result = await stack.operations.getDomainQueryHistory(
      domains: domains, forClientIP: "192.168.1.50", interval: interval)

    #expect(Set(result.keys) == Set(domains))
    for domain in domains {
      #expect(result[domain]?[serviceA.id] == .success(history(domain)))
      #expect(result[domain]?[serviceB.id] == .failure(.unauthorized))
    }
  }

  @Test func missingDomainInServerResultIsUnexpectedResponse() async {
    serviceA.getDomainQueryHistoryStub = .success(["example.com": history("example.com")])
    serviceB.getDomainQueryHistoryStub = .success([
      "example.com": history("example.com"),
      "www.example.com": history("www.example.com")
    ])
    let stack = makeStackWithTwoServers()

    let result = await stack.operations.getDomainQueryHistory(
      domains: ["example.com", "www.example.com"], forClientIP: "192.168.1.50", interval: interval)

    #expect(
      result["www.example.com"]?[serviceA.id]
        == .failure(.unexpectedResponse("No query history for www.example.com")))
    #expect(result["www.example.com"]?[serviceB.id] == .success(history("www.example.com")))
    #expect(result["example.com"]?[serviceA.id] == .success(history("example.com")))
  }

  @Test func noServersGivesEmptyPerDomainResults() async {
    let domains = ["example.com", "www.example.com"]
    let stack = makeStack(configs: [])

    let result = await stack.operations.getDomainQueryHistory(
      domains: domains, forClientIP: "192.168.1.50", interval: interval)

    #expect(Set(result.keys) == Set(domains))
    #expect(result.values.allSatisfy { $0.isEmpty })
  }
}

@MainActor
@Suite("MockDomainQueryHistoryReader")
struct MockDomainQueryHistoryReaderTests {
  private let interval = DateInterval(start: Date(timeIntervalSince1970: 1000.25), duration: 900)

  @Test func stubAndCallTracking() async {
    let mock = MockDomainQueryHistoryReader()
    let serverID = UUID()
    let expected: [String: [UUID: Result<DomainQueryHistory, ServerError>]] = [
      "example.com": [serverID: .success(history("example.com"))]
    ]
    mock.getDomainQueryHistoryStub = expected

    let result = await mock.getDomainQueryHistory(
      domains: ["example.com"], forClientIP: "192.168.1.50", interval: interval)

    #expect(result == expected)
    #expect(mock.getDomainQueryHistoryCallCount == 1)
    #expect(mock.getDomainQueryHistoryLastArgs?.domains == ["example.com"])
    #expect(mock.getDomainQueryHistoryLastArgs?.forClientIP == "192.168.1.50")
    #expect(mock.getDomainQueryHistoryLastArgs?.interval == interval)
  }

  @Test func handlerOverridesStub() async {
    let mock = MockDomainQueryHistoryReader()
    let serverID = UUID()
    let expected: [String: [UUID: Result<DomainQueryHistory, ServerError>]] = [
      "example.com": [serverID: .failure(.unauthorized)]
    ]
    mock.getDomainQueryHistoryHandler = { _, _, _ in expected }

    let result = await mock.getDomainQueryHistory(
      domains: ["example.com"], forClientIP: "192.168.1.50", interval: interval)

    #expect(result == expected)
    #expect(mock.getDomainQueryHistoryCallCount == 1)
  }
}

private func history(_ domain: String) -> DomainQueryHistory {
  DomainQueryHistory(
    entries: [
      DomainQueryEntry(
        domain: domain,
        timestamp: Date(timeIntervalSince1970: 1100),
        queryType: "A",
        clientIP: "192.168.1.50",
        handling: .permitted,
        status: "3",
        reply: nil)
    ],
    isComplete: true)
}

import Foundation
import HoleberryCore

/// Configurable mock implementing `DNSControlClient` with stub injection, call-count tracking, and failure injection.
@MainActor
public class MockPiholeAPI: DNSControlClient {
  public let id: UUID
  public var url: String
  public var version: PiholeVersion
  /// Simulated password-less state returned by `verifyCredential()`.
  public var isPasswordless = false

  public var checkStatusStub: Result<BlockingStatus, any Error> = .success(.enabled)
  public var checkStatusHandler: (() async throws -> BlockingStatus)?
  public private(set) var checkStatusCallCount = 0

  public var verifyCredentialStub: Result<Void, any Error> = .success(())
  public var verifyCredentialHandler: (() async throws -> Void)?
  public private(set) var verifyCredentialCallCount = 0

  public var setBlockingStub: Result<Void, any Error> = .success(())
  public private(set) var setBlockingCallCount = 0
  public var setBlockingLastEnabled: Bool?
  public var setBlockingLastDuration: TimeInterval?

  public var getRecentBlockedStub: Result<[BlockedDomain], any Error> = .success([])
  public private(set) var getRecentBlockedCallCount = 0
  /// Arguments passed to the most recent `getRecentBlocked(forClientIp:interval:)` call.
  public private(set) var getRecentBlockedLastArgs: (forClientIp: String?, interval: DateInterval)?

  public var getDomainQueryHistoryStub: Result<[String: DomainQueryHistory], any Error> = .success([:])
  public var getDomainQueryHistoryHandler:
    (([String], String, DateInterval) async throws -> [String: DomainQueryHistory])?
  public private(set) var getDomainQueryHistoryCallCount = 0
  public private(set) var getDomainQueryHistoryLastArgs:
    // swiftlint:disable:next large_tuple
    (domains: [String], forClientIP: String, interval: DateInterval)?

  public var getQuerySummaryStub: Result<QuerySummary, any Error> = .success(
    QuerySummary(totalQueries: 0, totalBlocked: 0)
  )
  public var getQuerySummaryHandler: (() async throws -> QuerySummary)?
  public private(set) var getQuerySummaryCallCount = 0

  public var getQueryCountHistoryStub: Result<[QueryCountSlot], any Error> = .success([])
  public var getQueryCountHistoryHandler: (() async throws -> [QueryCountSlot])?
  public private(set) var getQueryCountHistoryCallCount = 0

  public var getTopBlockedDomainsStub: Result<[BlockedDomainCount], any Error> = .success([])
  public var getTopBlockedDomainsHandler: ((Int) async throws -> [BlockedDomainCount])?
  public private(set) var getTopBlockedDomainsCallCount = 0
  public private(set) var getTopBlockedDomainsLastLimit: Int?

  public var getDeviceQueryCountsStub: Result<[DeviceQueryCount], any Error> = .success([])
  public var getDeviceQueryCountsHandler: ((Int) async throws -> [DeviceQueryCount])?
  public private(set) var getDeviceQueryCountsCallCount = 0
  public private(set) var getDeviceQueryCountsLastLimit: Int?

  public var refreshBlocklistsStub: Result<Void, any Error> = .success(())
  public private(set) var refreshBlocklistsCallCount = 0

  public var addDomainStub: Result<DomainAddOutcome, any Error> = .success(.added)
  public var addDomainHandler: ((String, DomainListType, String?) async throws -> DomainAddOutcome)?
  public var addDomainStubQueue: [Result<DomainAddOutcome, any Error>] = []
  public private(set) var addDomainComments: [String?] = []
  public private(set) var addDomainCallCount = 0
  public var addDomainLastDomain: String?
  public var addDomainLastList: DomainListType?
  public var addDomainLastComment: String?

  public var deleteDomainStub: Result<Void, any Error> = .success(())
  public var deleteDomainHandler: ((String, DomainListType) async throws -> Void)?
  public private(set) var deleteDomainCallCount = 0
  public var deleteDomainLastDomain: String?
  public var deleteDomainLastList: DomainListType?

  public var getDomainsStub: Result<[DomainEntry], any Error> = .success([])
  public var getDomainsHandler: ((DomainListType) async throws -> [DomainEntry])?
  /// Consumed before `getDomainsStub` when non-empty, so a test can answer
  /// successive reads differently.
  public var getDomainsStubQueue: [Result<[DomainEntry], any Error>] = []
  public private(set) var getDomainsCallCount = 0
  /// List passed to the most recent `getDomains(from:)` call.
  public var getDomainsLastList: DomainListType?

  public var getDomainStub: Result<DomainEntry?, any Error> = .success(nil)
  public var getDomainHandler: ((String) async throws -> DomainEntry?)?
  public private(set) var getDomainCallCount = 0
  public var getDomainLastDomain: String?
  public var getDomainLastList: DomainListType?

  public var closeHandler: (() async -> Void)?
  public private(set) var closeCallCount = 0

  public init(
    id: UUID = UUID(),
    url: String = "http://test.local",
    version: PiholeVersion = .v6
  ) {
    self.id = id
    self.url = url
    self.version = version
  }

  public func checkStatus() async throws -> BlockingStatus {
    checkStatusCallCount += 1
    if let checkStatusHandler { return try await checkStatusHandler() }
    return try checkStatusStub.get()
  }

  @discardableResult
  public func verifyCredential() async throws -> Bool {
    verifyCredentialCallCount += 1
    if let verifyCredentialHandler {
      try await verifyCredentialHandler()
      return isPasswordless
    }
    try verifyCredentialStub.get()
    return isPasswordless
  }

  public func setBlocking(enabled: Bool, duration: TimeInterval?) async throws {
    setBlockingCallCount += 1
    setBlockingLastEnabled = enabled
    setBlockingLastDuration = duration
    try setBlockingStub.get()
  }

  public func getRecentBlocked(forClientIp: String?, interval: DateInterval) async throws -> [BlockedDomain] {
    getRecentBlockedCallCount += 1
    getRecentBlockedLastArgs = (forClientIp, interval)
    return try getRecentBlockedStub.get()
  }

  public func getDomainQueryHistory(
    domains: [String], forClientIP: String, interval: DateInterval
  ) async throws -> [String: DomainQueryHistory] {
    getDomainQueryHistoryCallCount += 1
    getDomainQueryHistoryLastArgs = (domains, forClientIP, interval)
    if let getDomainQueryHistoryHandler {
      return try await getDomainQueryHistoryHandler(domains, forClientIP, interval)
    }
    return try getDomainQueryHistoryStub.get()
  }

  public func getQuerySummary() async throws -> QuerySummary {
    getQuerySummaryCallCount += 1
    if let getQuerySummaryHandler { return try await getQuerySummaryHandler() }
    return try getQuerySummaryStub.get()
  }

  public func getQueryCountHistory() async throws -> [QueryCountSlot] {
    getQueryCountHistoryCallCount += 1
    if let getQueryCountHistoryHandler { return try await getQueryCountHistoryHandler() }
    return try getQueryCountHistoryStub.get()
  }

  public func getTopBlockedDomains(limit: Int) async throws -> [BlockedDomainCount] {
    getTopBlockedDomainsCallCount += 1
    getTopBlockedDomainsLastLimit = limit
    if let getTopBlockedDomainsHandler { return try await getTopBlockedDomainsHandler(limit) }
    return try getTopBlockedDomainsStub.get()
  }

  public func getDeviceQueryCounts(limit: Int) async throws -> [DeviceQueryCount] {
    getDeviceQueryCountsCallCount += 1
    getDeviceQueryCountsLastLimit = limit
    if let getDeviceQueryCountsHandler { return try await getDeviceQueryCountsHandler(limit) }
    return try getDeviceQueryCountsStub.get()
  }

  public func refreshBlocklists() async throws {
    refreshBlocklistsCallCount += 1
    try refreshBlocklistsStub.get()
  }

  public func addDomain(_ domain: String, to list: DomainListType, comment: String?) async throws -> DomainAddOutcome {
    addDomainCallCount += 1
    addDomainLastDomain = domain
    addDomainLastList = list
    addDomainLastComment = comment
    addDomainComments.append(comment)
    if let addDomainHandler { return try await addDomainHandler(domain, list, comment) }
    if !addDomainStubQueue.isEmpty { return try addDomainStubQueue.removeFirst().get() }
    return try addDomainStub.get()
  }

  public func deleteDomain(_ domain: String, from list: DomainListType) async throws {
    deleteDomainCallCount += 1
    deleteDomainLastDomain = domain
    deleteDomainLastList = list
    if let deleteDomainHandler { return try await deleteDomainHandler(domain, list) }
    try deleteDomainStub.get()
  }

  public func getDomains(from list: DomainListType) async throws -> [DomainEntry] {
    getDomainsLastList = list
    if let getDomainsHandler {
      getDomainsCallCount += 1
      return try await getDomainsHandler(list)
    }
    return try nextGetDomainsResult()
  }

  public func getDomain(_ domain: String, from list: DomainListType) async throws -> DomainEntry? {
    getDomainCallCount += 1
    getDomainLastDomain = domain
    getDomainLastList = list
    if let getDomainHandler { return try await getDomainHandler(domain) }
    return try getDomainStub.get()
  }

  private func nextGetDomainsResult() throws -> [DomainEntry] {
    getDomainsCallCount += 1
    if !getDomainsStubQueue.isEmpty {
      return try getDomainsStubQueue.removeFirst().get()
    }
    return try getDomainsStub.get()
  }

  public func close() async {
    closeCallCount += 1
    await closeHandler?()
  }
}

import Combine
import Foundation
import HoleberryCore

/// Configurable mock implementing `ServerOperating` with stub injection and
/// call-count tracking.
@MainActor
public final class MockServerOperator: ServerOperating {
  @Published public var servers: [ServerConfig] = []
  public var serversPublisher: Published<[ServerConfig]>.Publisher { $servers }

  public init() {}

  public func displayLabel(for id: UUID) -> String? {
    servers.first { $0.id == id }?.displayName
  }

  public var getBlockingStatusStub: [UUID: Result<BlockingStatus, ServerError>] = [:]
  public private(set) var getBlockingStatusCallCount = 0
  public private(set) var getBlockingStatusLastScope: ServerScope?
  /// One-shot: the next `getBlockingStatus()` awaits this before returning.
  public var getBlockingStatusGate: (@MainActor () async -> Void)?

  public var setBlockingStub: [UUID: Bool] = [:]
  public private(set) var setBlockingCallCount = 0
  public var setBlockingLastEnabled: Bool?
  public var setBlockingLastDuration: TimeInterval?
  public private(set) var setBlockingLastScope: ServerScope?
  /// One-shot: the next `setBlocking()` awaits this before returning.
  public var setBlockingGate: (@MainActor () async -> Void)?

  public var getQuerySummaryStub: [UUID: Result<QuerySummary, ServerError>] = [:]
  public private(set) var getQuerySummaryCallCount = 0
  public private(set) var getQuerySummaryLastScope: ServerScope?
  public var getQuerySummaryHandler: (@MainActor (ServerScope) async -> [UUID: Result<QuerySummary, ServerError>])?
  public var getQuerySummaryResponses: [[UUID: Result<QuerySummary, ServerError>]] = []
  /// One-shot: runs inside `getQuerySummary()` after the last queued response.
  public var getQuerySummaryGate: (@MainActor () async -> Void)?

  public var refreshBlocklistsStub: [UUID: Result<Void, ServerError>] = [:]
  public private(set) var refreshBlocklistsCallCount = 0
  public private(set) var refreshBlocklistsLastScope: ServerScope?
  /// One-shot: the next `refreshBlocklists()` awaits this before returning.
  public var refreshBlocklistsGate: (@MainActor () async -> Void)?

  public var getRecentBlockedStub: [UUID: Result<[BlockedDomain], ServerError>] = [:]
  public private(set) var getRecentBlockedCallCount = 0
  public private(set) var getRecentBlockedLastClientIp: String?
  public private(set) var getRecentBlockedLastInterval: DateInterval?
  public private(set) var getRecentBlockedLastScope: ServerScope?
  /// One-shot: the next `getRecentBlocked()` awaits this before returning.
  public var getRecentBlockedGate: (@MainActor () async -> Void)?

  public var getDeviceQueryCountsStub: [UUID: Result<[DeviceQueryCount], ServerError>] = [:]
  public private(set) var getDeviceQueryCountsCallCount = 0
  public private(set) var getDeviceQueryCountsLastScope: ServerScope?
  public var getDeviceQueryCountsHandler:
    (@MainActor (ServerScope) async -> [UUID: Result<[DeviceQueryCount], ServerError>])?
  /// One-shot: the next `getDeviceQueryCounts()` awaits this before returning.
  public var getDeviceQueryCountsGate: (@MainActor () async -> Void)?

  public func getBlockingStatus(scope: ServerScope) async -> [UUID: Result<BlockingStatus, ServerError>] {
    getBlockingStatusCallCount += 1
    getBlockingStatusLastScope = scope
    if let gate = getBlockingStatusGate {
      getBlockingStatusGate = nil
      await gate()
    }
    return scoped(getBlockingStatusStub, to: scope)
  }

  public var checkServerStub: [UUID: Result<BlockingStatus, ServerError>] = [:]
  public private(set) var checkServerCallCount = 0
  public private(set) var checkServerLastID: UUID?
  /// One-shot: the next `checkServer(id:)` awaits this before returning.
  public var checkServerGate: (@MainActor () async -> Void)?

  public func checkServer(id: UUID) async -> Result<BlockingStatus, ServerError>? {
    checkServerCallCount += 1
    checkServerLastID = id
    if let gate = checkServerGate {
      checkServerGate = nil
      await gate()
    }
    return checkServerStub[id]
  }

  public func setBlocking(enabled: Bool, duration: TimeInterval?, scope: ServerScope) async -> [UUID: Bool] {
    setBlockingCallCount += 1
    setBlockingLastEnabled = enabled
    setBlockingLastDuration = duration
    setBlockingLastScope = scope
    if let gate = setBlockingGate {
      setBlockingGate = nil
      await gate()
    }
    return setBlockingStub
  }

  public func getQuerySummary(scope: ServerScope) async -> [UUID: Result<QuerySummary, ServerError>] {
    getQuerySummaryCallCount += 1
    getQuerySummaryLastScope = scope
    if let getQuerySummaryHandler {
      return await getQuerySummaryHandler(scope)
    }
    if !getQuerySummaryResponses.isEmpty {
      let result = getQuerySummaryResponses.removeFirst()
      if getQuerySummaryResponses.isEmpty {
        if let gate = getQuerySummaryGate {
          getQuerySummaryGate = nil
          await gate()
        }
      }
      return scoped(result, to: scope)
    }
    return scoped(getQuerySummaryStub, to: scope)
  }

  private func scoped<Value>(
    _ results: [UUID: Result<Value, ServerError>], to scope: ServerScope
  ) -> [UUID: Result<Value, ServerError>] {
    switch scope {
    case .all:
      let configuredIDs = Set(servers.map(\.id))
      return results.filter { configuredIDs.contains($0.key) }
    case .server(let id):
      guard servers.contains(where: { $0.id == id }) else {
        return [id: .failure(.unknown("Server not found"))]
      }
      return [id: results[id] ?? .failure(.unknown("Server not found"))]
    case .noTarget:
      return [:]
    }
  }

  public func refreshBlocklists(scope: ServerScope) async -> [UUID: Result<Void, ServerError>] {
    refreshBlocklistsCallCount += 1
    refreshBlocklistsLastScope = scope
    if let gate = refreshBlocklistsGate {
      refreshBlocklistsGate = nil
      await gate()
    }
    return refreshBlocklistsStub
  }

  public func getRecentBlocked(
    forClientIp: String?, interval: DateInterval, scope: ServerScope
  ) async -> [UUID: Result<[BlockedDomain], ServerError>] {
    getRecentBlockedCallCount += 1
    getRecentBlockedLastClientIp = forClientIp
    getRecentBlockedLastInterval = interval
    getRecentBlockedLastScope = scope
    let stub = getRecentBlockedStub
    if let gate = getRecentBlockedGate {
      getRecentBlockedGate = nil
      await gate()
    }
    return scoped(stub, to: scope)
  }

  public func getDeviceQueryCounts(scope: ServerScope) async -> [UUID: Result<[DeviceQueryCount], ServerError>] {
    getDeviceQueryCountsCallCount += 1
    getDeviceQueryCountsLastScope = scope
    if let getDeviceQueryCountsHandler {
      return await getDeviceQueryCountsHandler(scope)
    }
    let stub = getDeviceQueryCountsStub
    if let gate = getDeviceQueryCountsGate {
      getDeviceQueryCountsGate = nil
      await gate()
    }
    return scoped(stub, to: scope)
  }
}

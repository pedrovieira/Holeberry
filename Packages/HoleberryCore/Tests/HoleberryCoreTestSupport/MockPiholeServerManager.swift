import Combine
import Foundation
import HoleberryCore

/// Configurable mock implementing `PiholeServerManaging` with stub injection and
/// call-count tracking.
@MainActor
public final class MockPiholeServerManager: PiholeServerManaging {
  @Published public var servers: [ServerConfig] = []
  public var serversPublisher: Published<[ServerConfig]>.Publisher { $servers }

  public init() {}

  public func displayLabel(for id: UUID) -> String? {
    servers.first { $0.id == id }?.displayName
  }

  public var getBlockingStatusStub: [UUID: Result<BlockingStatus, PiholeError>] = [:]
  public private(set) var getBlockingStatusCallCount = 0
  /// One-shot: the next `getBlockingStatus()` awaits this before returning.
  public var getBlockingStatusGate: (@MainActor () async -> Void)?

  public var setBlockingStub: [UUID: Bool] = [:]
  public private(set) var setBlockingCallCount = 0
  public var setBlockingLastEnabled: Bool?
  public var setBlockingLastDuration: TimeInterval?
  public private(set) var setBlockingLastScope: ServerScope?

  public var getQuerySummaryStub: [UUID: Result<QuerySummary, PiholeError>] = [:]
  public private(set) var getQuerySummaryCallCount = 0
  public var getQuerySummaryResponses: [[UUID: Result<QuerySummary, PiholeError>]] = []
  /// One-shot: runs inside `getQuerySummary()` after the last queued response.
  public var getQuerySummaryGate: (@MainActor () async -> Void)?

  public var updateGravityStub: [UUID: Result<Void, PiholeError>] = [:]
  public private(set) var updateGravityCallCount = 0
  public private(set) var updateGravityLastScope: ServerScope?
  /// One-shot: the next `updateGravity()` awaits this before returning.
  public var updateGravityGate: (@MainActor () async -> Void)?

  public var getRecentBlockedStub: Result<[BlockedDomain], any Error> = .success([])
  public private(set) var getRecentBlockedCallCount = 0
  public private(set) var getRecentBlockedLastClientIp: String?

  public func getBlockingStatus(scope: ServerScope) async -> [UUID: Result<BlockingStatus, PiholeError>] {
    getBlockingStatusCallCount += 1
    if let gate = getBlockingStatusGate {
      getBlockingStatusGate = nil
      await gate()
    }
    return scoped(getBlockingStatusStub, to: scope)
  }

  public var checkServerStub: [UUID: Result<BlockingStatus, PiholeError>] = [:]
  public private(set) var checkServerCallCount = 0
  public private(set) var checkServerLastID: UUID?
  /// One-shot: the next `checkServer(id:)` awaits this before returning.
  public var checkServerGate: (@MainActor () async -> Void)?

  public func checkServer(id: UUID) async -> Result<BlockingStatus, PiholeError>? {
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
    return setBlockingStub
  }

  public func getQuerySummary(scope: ServerScope) async -> [UUID: Result<QuerySummary, PiholeError>] {
    getQuerySummaryCallCount += 1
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
    _ results: [UUID: Result<Value, PiholeError>], to scope: ServerScope
  ) -> [UUID: Result<Value, PiholeError>] {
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

  public func updateGravity(scope: ServerScope) async -> [UUID: Result<Void, PiholeError>] {
    updateGravityCallCount += 1
    updateGravityLastScope = scope
    if let gate = updateGravityGate {
      updateGravityGate = nil
      await gate()
    }
    return updateGravityStub
  }

  public func getRecentBlocked(forClientIp: String?, interval: DateInterval) async throws -> [BlockedDomain] {
    getRecentBlockedCallCount += 1
    getRecentBlockedLastClientIp = forClientIp
    return try getRecentBlockedStub.get()
  }
}

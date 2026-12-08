import Combine
import Foundation
import Testing

@testable import HoleberryCore

/// Opt-in end-to-end tests for the browser-tab history check: real query-log
/// reads against the containers, then the workflow decision that uses them.
///
/// These live in `PiholeIntegrationTests` so they run under its `.serialized`
/// trait; authenticated v6 sessions created here would otherwise overlap the
/// session-count scenarios.
extension PiholeIntegrationTests {
  @Test("ALLOW history is read back for both hostnames", arguments: IntegrationEnvironment.selectedTargets)
  func allowedHistoryIsReadBack(_ target: IntegrationTarget) async throws {
    try await withContext(target) { context in
      let domain = uniqueHistoryDomain("allowed")
      let sibling = "www.\(domain)"
      _ = try await context.dig(domain)
      _ = try await context.dig(sibling)

      // One call for both spellings: v5 serves them from a single getAllQueries request.
      let histories = try await readHistory(context, domains: [domain, sibling]) {
        $0.values.allSatisfy { history in
          history.entries.contains { $0.handling == .permitted }
        }
      }

      for name in [domain, sibling] {
        let history = try #require(histories[name])
        #expect(history.isComplete)
        #expect(history.entries.contains { $0.handling == .permitted })
        #expect(history.entries.allSatisfy { $0.clientIP == browserClientIP })
        #expect(history.entries.allSatisfy { $0.domain == name })
      }
    }
  }

  @Test("BLOCK history is read back for a gravity domain", arguments: IntegrationEnvironment.selectedTargets)
  func blockedHistoryIsReadBack(_ target: IntegrationTarget) async throws {
    try await withContext(target) { context in
      let domain = "gravity.holeberry.test"

      // Re-dig on each poll: a concurrent blocking scenario may briefly disable
      // blocking, and the next query after it re-enables must show BLOCK.
      // A just-written query can also race FTL, so a transient read error is
      // retried inside the poll instead of failing the scenario.
      var lastError: (any Error)?
      var successfulInterval: DateInterval?
      do {
        try await pollUntil(timeout: .seconds(60), description: "BLOCK history for \(domain)") {
          do {
            _ = try await context.dig(domain)
            // A fresh window per dig keeps every retried query inside its interval.
            let interval = historyInterval()
            let histories = try await context.service.getDomainQueryHistory(
              domains: [domain], forClientIP: browserClientIP, interval: interval)
            lastError = nil
            let found = histories[domain]?.entries.contains { $0.handling == .ruleBlocked } == true
            if found { successfulInterval = interval }
            return found
          } catch {
            lastError = error
            return false
          }
        }
      } catch let error as PollingError {
        if case .timedOut = error, let lastError { throw lastError }
        throw error
      }

      let histories = try await context.service.getDomainQueryHistory(
        domains: [domain], forClientIP: browserClientIP, interval: successfulInterval ?? historyInterval())
      let history = try #require(histories[domain])
      #expect(history.entries.contains { $0.handling == .ruleBlocked })
      #expect(history.entries.allSatisfy { $0.clientIP == browserClientIP })
      #expect(history.entries.allSatisfy { $0.domain == domain })
    }
  }

  @Test("ALLOW history skips the allowlist write", arguments: IntegrationEnvironment.selectedTargets)
  func allowHistorySkipsAllowlistWrite(_ target: IntegrationTarget) async throws {
    try await withContext(target) { context in
      let domain = uniqueHistoryDomain("allowed")
      let sibling = "www.\(domain)"
      context.registerOwnedDomain(domain, in: .allow)
      context.registerOwnedDomain(sibling, in: .allow)
      _ = try await context.dig(domain)
      _ = try await context.dig(sibling)

      _ = try await readHistory(context, domains: [domain, sibling]) {
        $0.values.allSatisfy { history in
          history.entries.contains { $0.handling == .permitted }
        }
      }

      let workflow = LiveBrowserDomainUnblocker(
        servers: SingleServerCatalog(config: context.config),
        history: ContextHistory(context: context),
        unblocks: ContextUnblocking(context: context),
        networkInterface: FixedLocalIPAddress(browserClientIP)
      )
      let result = await workflow.unblock(domain: domain, duration: 300)

      #expect(result.outcome == .notBlocked)
      #expect(result.allowedDomains.sorted() == [domain, sibling].sorted())
      #expect(result.mutations.isEmpty)
      #expect(try await context.service.getDomain(domain, from: .allow) == nil)
      #expect(try await context.service.getDomain(sibling, from: .allow) == nil)
    }
  }
}

/// `dig` runs inside each container, so Pi-hole records the loopback client.
private let browserClientIP = "127.0.0.1"

private func uniqueHistoryDomain(_ prefix: String) -> String {
  "\(prefix)-\(UUID().uuidString.prefix(8).lowercased()).holeberry.test"
}

private func historyInterval() -> DateInterval {
  let end = Date().addingTimeInterval(2)
  return DateInterval(start: end.addingTimeInterval(-900), end: end)
}

@MainActor
private func readHistory(
  _ context: IntegrationContext,
  domains: [String],
  until condition: ([String: DomainQueryHistory]) -> Bool
) async throws -> [String: DomainQueryHistory] {
  var latest: [String: DomainQueryHistory] = [:]
  var lastError: (any Error)?
  do {
    try await pollUntil(description: "query history for \(domains.joined(separator: ", "))") {
      do {
        // A fresh window per attempt keeps a long poll inside the interval.
        latest = try await context.service.getDomainQueryHistory(
          domains: domains, forClientIP: browserClientIP, interval: historyInterval())
        lastError = nil
        return condition(latest)
      } catch {
        lastError = error
        return false
      }
    }
  } catch let error as PollingError {
    if case .timedOut = error, let lastError { throw lastError }
    throw error
  }
  return latest
}

/// `ServerCatalog` over one integration context.
@MainActor
private final class SingleServerCatalog: ServerCatalog {
  @Published private var stored: [ServerConfig]
  private let label: String

  var servers: [ServerConfig] { stored }
  var serversPublisher: Published<[ServerConfig]>.Publisher { $stored }

  init(config: ServerConfig) {
    self.stored = [config]
    self.label = config.label ?? config.url
  }

  func displayLabel(for id: UUID) -> String? {
    id == stored.first?.id ? label : nil
  }
}

/// Forwards the workflow's fan-out read to the context's real client.
@MainActor
private final class ContextHistory: DomainQueryHistoryReading {
  private let context: IntegrationContext

  init(context: IntegrationContext) {
    self.context = context
  }

  func getDomainQueryHistory(
    domains: [String], forClientIP: String, interval: DateInterval
  ) async -> [String: [UUID: Result<DomainQueryHistory, ServerError>]] {
    do {
      let histories = try await context.service.getDomainQueryHistory(
        domains: domains, forClientIP: forClientIP, interval: interval)
      return histories.mapValues { [context.config.id: .success($0)] }
    } catch {
      let error = error as? ServerError ?? .unknown(error.localizedDescription)
      return Dictionary(
        uniqueKeysWithValues: domains.map { ($0, [context.config.id: Result.failure(error)]) })
    }
  }
}

/// Forwards the workflow's writes to the context's real coordinator.
@MainActor
private final class ContextUnblocking: DomainUnblocking {
  private let context: IntegrationContext

  init(context: IntegrationContext) {
    self.context = context
  }

  func unblock(domain: String, duration: TimeInterval) async throws -> [UUID: DomainUnblockOutcome] {
    [context.config.id: try await context.unblocks.unblockDomain(domain, duration: duration)]
  }

  func addToAllowlist(domain: String) async -> [UUID: DomainUnblockOutcome] {
    do {
      return [context.config.id: try await context.unblocks.unblockDomain(domain, duration: nil)]
    } catch {
      return [:]
    }
  }

  func unblockHostname(
    _ hostname: String, duration: TimeInterval?
  ) async -> [UUID: Result<DomainUnblockOutcome, ServerError>] {
    do {
      return [context.config.id: .success(try await context.unblocks.unblockDomain(hostname, duration: duration))]
    } catch {
      return [context.config.id: .failure(error as? ServerError ?? .unknown(error.localizedDescription))]
    }
  }

  func ownsTemporaryUnblock(hostname: String) -> Bool {
    context.unblocks.ownsTemporaryUnblock(hostname)
  }
}

private struct FixedLocalIPAddress: LocalIPAddressProviding {
  let address: String

  init(_ address: String) {
    self.address = address
  }

  func localIPAddress() -> String? {
    address
  }
}

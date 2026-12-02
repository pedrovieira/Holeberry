import Foundation
import OSLog

/// Multi-server domain unblocking over the configured servers.
///
/// This is the interim home for the manager's domain actions until phase 4
/// replaces it with per-server coordinators.
@MainActor
public final class DomainUnblockService: DomainUnblocking {
  private let registry: ServerRegistry
  private let logger = Logger(subsystem: Logger.appSubsystem, category: "domain-unblock")
  private struct UnblockKey: Hashable {
    let serverID: UUID
    let domain: String
  }
  private var inProgressUnblocks: Set<UnblockKey> = []

  public init(registry: ServerRegistry) {
    self.registry = registry
  }

  /// Unblock a domain on all servers, preserving per-server changes, skips, and errors.
  private func unblockOnAllServers(
    _ domain: String,
    duration: TimeInterval?,
    targets: [(id: UUID, handle: (any PiholeServiceProviding)?)]
  ) async -> [UUID: Result<DomainUnblockOutcome, any Error>] {
    let identity = PiholeDomain.identity(domain)
    let stripped = identity.hasPrefix("www.") ? String(identity.dropFirst(4)) : identity
    return await withTaskGroup(of: (UUID, Result<DomainUnblockOutcome, any Error>).self) { group in
      for target in targets {
        let id = target.id
        let svc = target.handle
        group.addTask {
          do {
            guard let svc else { return (id, .failure(PiholeError.unknown("Server not found"))) }
            let outcome = try await self.unblockOnServer(stripped, duration: duration, serverID: id, service: svc)
            return (id, .success(outcome))
          } catch {
            return (id, .failure(error))
          }
        }
      }
      var results: [UUID: Result<DomainUnblockOutcome, any Error>] = [:]
      for await (id, result) in group {
        results[id] = result
      }
      return results
    }
  }

  private func unblockOnServer(
    _ domain: String, duration: TimeInterval?, serverID: UUID, service: any PiholeServiceProviding
  ) async throws -> DomainUnblockOutcome {
    try Task.checkCancellation()
    let key = UnblockKey(serverID: serverID, domain: domain)
    // MainActor serializes this insertion, but calls can overlap across awaits.
    // Hold the key through retries and timer persistence: duplicates skip silently
    // (first request wins), while other server/domain keys can proceed.
    guard inProgressUnblocks.insert(key).inserted else { return .inProgress }
    defer { inProgressUnblocks.remove(key) }

    return try await service.unblockDomain(domain, duration: duration)
  }

  public func unblock(domain: String, duration: TimeInterval) async throws -> [UUID: DomainUnblockOutcome] {
    let targets = registry.snapshot(.all)
    guard !targets.isEmpty else { throw PiholeError.unknown("No configured Pi-hole instance") }

    let results = await unblockOnAllServers(domain, duration: duration, targets: targets)
    let outcomes = results.compactMapValues { try? $0.get() }
    guard !outcomes.isEmpty else {
      // The pre-await snapshot decides which failure surfaces, so a server
      // deleted mid-run still contributes its failure in saved order.
      for target in targets {
        if case .failure(let error)? = results[target.id] {
          throw error
        }
      }
      throw PiholeError.unknown("Failed to unblock on all servers")
    }
    return outcomes
  }

  public func addToAllowlist(domain: String) async -> [UUID: DomainUnblockOutcome] {
    let results = await unblockOnAllServers(domain, duration: nil, targets: registry.snapshot(.all))
    for (configId, result) in results {
      if case .failure(let error) = result {
        let label = registry.servers.first { $0.id == configId }?.label ?? configId.uuidString
        self.logger.warning(
          "Allowlist failed on \(label): \(error.localizedDescription, privacy: .public)"
        )
      }
    }
    return results.compactMapValues { try? $0.get() }
  }
}

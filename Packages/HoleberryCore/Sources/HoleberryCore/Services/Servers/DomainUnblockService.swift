import Foundation
import OSLog

/// Multi-server domain unblocking over the configured servers.
///
/// Applies a domain change to every configured server and reports a per-server
/// outcome, so one failing server does not hide the others' results. Each
/// server's work runs through its `DomainUnblockCoordinator`.
@MainActor
public final class DomainUnblockService: DomainUnblocking {
  private let registry: ServerRegistry
  private let executor: ServerOperationExecutor
  private let logger = Logger(subsystem: Logger.appSubsystem, category: "domain-unblock")

  public init(registry: ServerRegistry) {
    self.registry = registry
    self.executor = ServerOperationExecutor(registry: registry)
  }

  /// Restores and reconciles saved temporary unblocks. Call once after `lifecycle.start()`.
  public func start() {
    for target in registry.snapshot(.all) {
      target.handle?.unblocks.start()
    }
  }

  /// Unblock a domain on all servers, preserving per-server changes, skips, and errors.
  private func unblockOnAllServers(
    _ domain: String,
    duration: TimeInterval?
  ) async -> [UUID: Result<DomainUnblockOutcome, any Error>] {
    let identity = PiholeDomain.identity(domain)
    let stripped = identity.hasPrefix("www.") ? String(identity.dropFirst(4)) : identity
    // Keep each server's original error: ServerOperationExecutor wraps non-ServerError
    // values, but callers observe the raw error (including CancellationError).
    let results = await executor.runOnHandles(.all) { handle -> Result<DomainUnblockOutcome, any Error> in
      do {
        let outcome = try await handle.unblocks.unblockDomain(stripped, duration: duration)
        return .success(outcome)
      } catch {
        return .failure(error)
      }
    }
    return results.mapValues { $0.mapError { $0 as any Error }.flatMap { $0 } }
  }

  public func unblock(domain: String, duration: TimeInterval) async throws -> [UUID: DomainUnblockOutcome] {
    let targets = registry.snapshot(.all)
    guard !targets.isEmpty else { throw ServerError.unknown("No configured Pi-hole instance") }

    let results = await unblockOnAllServers(domain, duration: duration)
    let outcomes = results.compactMapValues { try? $0.get() }
    guard !outcomes.isEmpty else {
      // The pre-await snapshot decides which failure surfaces, so a server
      // deleted mid-run still contributes its failure in saved order.
      for target in targets {
        if case .failure(let error)? = results[target.id] {
          throw error
        }
      }
      throw ServerError.unknown("Failed to unblock on all servers")
    }
    return outcomes
  }

  public func addToAllowlist(domain: String) async -> [UUID: DomainUnblockOutcome] {
    let results = await unblockOnAllServers(domain, duration: nil)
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

  public func unblockHostname(
    _ hostname: String, duration: TimeInterval?
  ) async -> [UUID: Result<DomainUnblockOutcome, ServerError>] {
    await executor.runOnHandles(.all) { handle in
      try await handle.unblocks.unblockDomain(hostname, duration: duration)
    }
  }

  public func ownsTemporaryUnblock(hostname: String) -> Bool {
    registry.snapshot(.all).contains { target in
      target.handle?.unblocks.ownsTemporaryUnblock(hostname) == true
    }
  }
}

import Foundation
import OSLog

/// Multi-server domain unblocking over the configured servers.
///
/// Applies a domain change to the servers in the requested scope and reports
/// a per-server outcome, so one failing server does not hide the others'
/// results. Each server's work runs through its `DomainUnblockCoordinator`.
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

  public func unblock(
    domain: String, duration: TimeInterval?, scope: ServerScope
  ) async -> [UUID: Result<DomainUnblockOutcome, ServerError>] {
    let results = await executor.runOnHandles(scope) { handle in
      try await handle.unblocks.unblockDomain(domain, duration: duration)
    }
    for (configId, result) in results {
      if case .failure(let error) = result {
        let label = registry.servers.first { $0.id == configId }?.label ?? configId.uuidString
        logger.warning(
          "Unblock failed on \(label): \(ServerError.logDescription(for: error), privacy: .public)"
        )
      }
    }
    return results
  }

  public func ownsTemporaryUnblock(hostname: String) -> Bool {
    registry.snapshot(.all).contains { target in
      target.handle?.unblocks.ownsTemporaryUnblock(hostname) == true
    }
  }
}

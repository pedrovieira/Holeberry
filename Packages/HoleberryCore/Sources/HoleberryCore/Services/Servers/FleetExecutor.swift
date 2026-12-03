import Foundation

/// Runs one operation against the servers selected by a scope.
///
/// This is the old manager's `performOnServers` moved, now shared by
/// `FleetOperations` and `DomainUnblockService`: the targets are snapshotted
/// before the operation awaits, a missing handle is a "Server not found"
/// failure, and a non-`PiholeError` error is wrapped as `.unknown`. The
/// executor never retries an operation.
@MainActor
struct FleetExecutor {
  private let registry: ServerRegistry

  init(registry: ServerRegistry) {
    self.registry = registry
  }

  func run<Value: Sendable>(
    _ scope: ServerScope,
    _ operation: @escaping @MainActor @Sendable (any PiholeServiceProviding) async throws -> Value
  ) async -> [UUID: Result<Value, PiholeError>] {
    let targets = registry.snapshot(scope)
    return await withTaskGroup(of: (UUID, Result<Value, PiholeError>).self) { group in
      for target in targets {
        group.addTask {
          guard let handle = target.handle else {
            return (target.id, .failure(.unknown("Server not found")))
          }
          do {
            return (target.id, .success(try await operation(handle)))
          } catch {
            return (target.id, .failure(error as? PiholeError ?? .unknown(error.localizedDescription)))
          }
        }
      }
      var results: [UUID: Result<Value, PiholeError>] = [:]
      for await (id, result) in group {
        results[id] = result
      }
      return results
    }
  }
}

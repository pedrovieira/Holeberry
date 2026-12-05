import Foundation

/// Runs one operation against the servers selected by a scope.
///
/// Shared by `ServerOperator` and `DomainUnblockService`: the targets are
/// snapshotted before the operation awaits, a missing handle is a "Server not
/// found" failure, and a non-`ServerError` error is wrapped as `.unknown`. The
/// executor never retries an operation.
@MainActor
struct ServerOperationExecutor {
  private let registry: ServerRegistry

  init(registry: ServerRegistry) {
    self.registry = registry
  }

  func run<Value: Sendable>(
    _ scope: ServerScope,
    _ operation: @escaping @MainActor @Sendable (ServerConnection) async throws -> Value
  ) async -> [UUID: Result<Value, ServerError>] {
    await runOnHandles(scope) { try await operation($0.connection) }
  }

  func runOnHandles<Value: Sendable>(
    _ scope: ServerScope,
    _ operation: @escaping @MainActor @Sendable (ServerHandle) async throws -> Value
  ) async -> [UUID: Result<Value, ServerError>] {
    let targets = registry.snapshot(scope)
    return await withTaskGroup(of: (UUID, Result<Value, ServerError>).self) { group in
      for target in targets {
        group.addTask {
          guard let handle = target.handle else {
            return (target.id, .failure(.unknown("Server not found")))
          }
          do {
            return (target.id, .success(try await operation(handle)))
          } catch {
            return (target.id, .failure(error as? ServerError ?? .unknown(error.localizedDescription)))
          }
        }
      }
      var results: [UUID: Result<Value, ServerError>] = [:]
      for await (id, result) in group {
        results[id] = result
      }
      return results
    }
  }
}

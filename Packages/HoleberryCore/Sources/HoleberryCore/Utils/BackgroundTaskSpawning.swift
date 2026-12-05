import Foundation

/// Starts unstructured background work. Production uses `LiveBackgroundTaskSpawner`;
/// tests inject a tracking spawner so they can await the work deterministically.
@MainActor
public protocol BackgroundTaskSpawning {
  @discardableResult
  func spawn(_ operation: @escaping @MainActor () async -> Void) -> Task<Void, Never>
}

/// The production spawner: a main-actor `Task`, exactly like a bare `Task { … }`.
public struct LiveBackgroundTaskSpawner: BackgroundTaskSpawning {
  public init() {}

  @discardableResult
  public func spawn(_ operation: @escaping @MainActor () async -> Void) -> Task<Void, Never> {
    Task { await operation() }
  }
}

import Foundation

/// The operation did not finish before its deadline.
public struct TimeoutError: Error, LocalizedError, Sendable {
  public init() {}

  public var errorDescription: String? { "Timed out" }
}

/// Runs `operation` with a deadline. The first result wins.
///
/// `sleep` is injectable so tests can control which side finishes first.
public func withThrowingTimeout<T: Sendable>(
  seconds: TimeInterval,
  sleep: @escaping @Sendable (TimeInterval) async throws -> Void = { try await sleepForSeconds($0) },
  operation: @escaping @MainActor @Sendable () async throws -> T
) async throws -> T {
  try await withThrowingTaskGroup(of: T.self) { group in
    group.addTask {
      try await operation()
    }
    group.addTask {
      try await sleep(seconds)
      throw TimeoutError()
    }
    guard let result = try await group.next() else {
      throw TimeoutError()
    }
    group.cancelAll()
    return result
  }
}

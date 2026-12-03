import Foundation
import HoleberryCore

/// Configurable mock implementing `AuthSessionProviding` for unit tests.
public final class MockAuthSessionProvider: AuthSessionProviding, @unchecked Sendable {
  /// Closure invoked by `authorizedRequest` to simulate the auth-wrapped call.
  /// Defaults to successfully returning the operation's result.
  public var authorizedRequestStub: (@Sendable (String) async throws -> (Data, HTTPURLResponse))?

  /// Tracks how many times `close` was called.
  public private(set) var closeCallCount = 0

  /// Optional hook to hold `close` in flight (e.g. behind a `CallGate`).
  public var closeHandler: (@Sendable () async -> Void)?

  /// The SID passed to the operation closure.
  public var stubbedSID = "mock-sid"

  /// Simulated password-less state reported to the service.
  public var isPasswordless = false

  public init() {}

  public func authorizedRequest<T: Sendable>(
    _ operation: @Sendable (String) async throws -> (T, HTTPURLResponse)
  ) async throws -> T {
    if let stub = authorizedRequestStub {
      // When a stub is set, bypass the operation entirely.
      // The V6 service always uses T = (Data, HTTPURLResponse),
      // and the stub returns (Data, HTTPURLResponse) — a direct match.
      return try await stub(stubbedSID) as! T
    }
    let (result, _) = try await operation(stubbedSID)
    return result
  }

  public func close() async {
    closeCallCount += 1
    await closeHandler?()
  }
}

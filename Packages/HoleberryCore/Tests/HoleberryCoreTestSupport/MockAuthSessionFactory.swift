import Foundation
import HoleberryCore

/// Configurable mock implementing `AuthSessionFactory` for unit tests.
public final class MockAuthSessionFactory: AuthSessionFactory, @unchecked Sendable {
  /// If set, `makeSession` returns this provider; otherwise throws the error.
  package var stubbedProvider: (any AuthSessionProviding)?
  /// Error thrown by `makeSession`.
  public var stubbedError: (any Error)?

  public init() {}

  package func makeSession(
    host: URL,
    password: String,
    urlSession: any HTTPRequestable,
    piHoleVersion: ServerVersion
  ) throws -> any AuthSessionProviding {
    if let stubbedError { throw stubbedError }
    return stubbedProvider ?? MockAuthSessionProvider()
  }
}

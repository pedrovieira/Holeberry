import Foundation

/// Creates ``AuthSessionProviding`` instances for a Pi-hole host.
///
/// Returns an auth session for v6 instances; throws for unsupported versions.
package protocol AuthSessionFactory: Sendable {
  func makeSession(
    host: URL,
    password: String,
    urlSession: any HTTPRequestable,
    piHoleVersion: ServerVersion
  ) throws -> any AuthSessionProviding
}

struct ConcreteAuthSessionFactory: AuthSessionFactory {
  func makeSession(
    host: URL,
    password: String,
    urlSession: any HTTPRequestable,
    piHoleVersion: ServerVersion
  ) throws -> any AuthSessionProviding {
    guard piHoleVersion == .v6 else {
      throw ServerError.unknown("Auth session is only supported for Pi-hole v6")
    }
    return AuthV6SessionProvider(host: host, password: password, urlSession: urlSession)
  }
}

import Foundation
import HoleberryCoreTestSupport
import Testing

@testable import HoleberryCore

/// Opt-in login scenarios against the dedicated `pihole-v6-2fa` container.
@Suite(
  "Two-factor login",
  .serialized,
  .enabled(if: IntegrationEnvironment.isEnabled),
  .enabled(if: IntegrationEnvironment.isSelected(.v6))
)
@MainActor
struct PiholeTwoFactorTests {
  @Test("the main password reports 2FA")
  func mainPasswordReportsTwoFactorRequired() async throws {
    let baseURL = IntegrationEnvironment.v6TwoFactorBaseURL
    try await withIntegrationLifecycle { lifecycle, registry, keychain, defaults in
      await #expect(throws: ServerError.totpRequired) {
        try await lifecycle.addServer(
          label: "v6 2FA main password",
          url: baseURL.absoluteString,
          credential: IntegrationEnvironment.v6Password
        )
      }
      #expect(registry.servers.isEmpty)
      #expect(keychain.storedCount == 0)
      let persisted = ConcreteConnectionStore(
        serversSuite: defaults,
        keychain: keychain
      ).loadServers()
      #expect(persisted.isEmpty)
    }
  }

  @Test("the app password adds the server and checks credentials")
  func appPasswordAddsServer() async throws {
    let baseURL = IntegrationEnvironment.v6TwoFactorBaseURL
    let appPassword = IntegrationEnvironment.v6TwoFactorAppPassword
    try await withIntegrationLifecycle { lifecycle, registry, keychain, defaults in
      try await lifecycle.addServer(
        label: "v6 2FA app password",
        url: baseURL.absoluteString,
        credential: appPassword
      )

      #expect(registry.servers.count == 1)
      let server = try #require(registry.servers.first)
      #expect(server.version == .v6)
      #expect(keychain.storedCount == 1)
      #expect(keychain.credential(for: server.id) == appPassword)
      let persisted = ConcreteConnectionStore(
        serversSuite: defaults,
        keychain: keychain
      ).loadServers()
      #expect(persisted.count == 1)

      await #expect(throws: ServerError.totpRequired) {
        _ = try await lifecycle.verifyCredential(
          id: server.id,
          credential: IntegrationEnvironment.v6Password
        )
      }
      let isPasswordless = try await lifecycle.verifyCredential(
        id: server.id,
        credential: appPassword
      )
      #expect(isPasswordless == false)

      #expect(lifecycle.deleteServer(id: server.id))
      #expect(registry.servers.isEmpty)
      #expect(keychain.storedCount == 0)
      let afterDelete = ConcreteConnectionStore(
        serversSuite: defaults,
        keychain: keychain
      ).loadServers()
      #expect(afterDelete.isEmpty)
    }
  }

  @Test("a wrong password is invalid")
  func wrongPasswordIsInvalidCredentials() async throws {
    let baseURL = IntegrationEnvironment.v6TwoFactorBaseURL
    try await withIntegrationLifecycle { lifecycle, registry, keychain, defaults in
      await #expect(throws: ServerError.invalidCredentials) {
        try await lifecycle.addServer(
          label: "v6 2FA wrong password",
          url: baseURL.absoluteString,
          credential: "definitely-wrong-password"
        )
      }
      #expect(registry.servers.isEmpty)
      #expect(keychain.storedCount == 0)
      let persisted = ConcreteConnectionStore(
        serversSuite: defaults,
        keychain: keychain
      ).loadServers()
      #expect(persisted.isEmpty)
    }
  }
}

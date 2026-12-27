import Testing

@testable import HoleberryCore

/// End-to-end proof that a v6 indefinite disable replaces a timed disable.
///
/// These live in `PiholeIntegrationTests` so they inherit its `.serialized`
/// trait: they change shared blocking state on the same containers.
extension PiholeIntegrationTests {
  @Test(
    "indefinite disable replaces a timed one",
    arguments: IntegrationEnvironment.selectedTargets.filter { $0 == .v6 || $0 == .v6Open }
  )
  func indefiniteDisableReplacesTimer(_ target: IntegrationTarget) async throws {
    try await withContext(target) { context in
      context.registerBlockingRestoration(enabled: true)

      try await context.service.setBlocking(enabled: false, duration: 60)
      guard case .disabled(.remaining(let remaining)) = try await context.service.checkStatus() else {
        Issue.record("expected a timed disable")
        return
      }
      #expect(remaining > 50 && remaining <= 60)

      try await context.service.setBlocking(enabled: false, duration: nil)
      #expect(try await context.service.checkStatus() == .disabled(.indefinite))

      try await context.service.setBlocking(enabled: true, duration: nil)
      #expect(try await context.service.checkStatus() == .enabled)
    }
  }
}

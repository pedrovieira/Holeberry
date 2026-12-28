import Foundation
import HoleberryCoreTestSupport
import Testing

@testable import HoleberryCore

/// End-to-end proof that pausing one server leaves the other active.
///
/// These live in `PiholeIntegrationTests` so they inherit its `.serialized`
/// trait: they change shared blocking state on the same containers.
extension PiholeIntegrationTests {
  @Test(
    "a pause on one server leaves the other active",
    .enabled(if: IntegrationEnvironment.isSelected(.v5) && IntegrationEnvironment.isSelected(.v6))
  )
  func oneServerPauseLeavesTheOtherActive() async throws {
    try await withV5AndV6Servers { registry, connections, v5ID, v6ID in
      let operations = ServerOperator(registry: registry, connections: connections)

      #expect(
        await operations.setBlocking(
          enabled: false, duration: 60, scope: .server(v6ID)) == [v6ID: true])
      let paused = await operations.getBlockingStatus(scope: .all)
      #expect(paused[v5ID] == .success(.enabled))
      guard case .success(.disabled(.remaining)) = paused[v6ID] else {
        Issue.record("expected v6 to be paused")
        return
      }
      #expect(
        await operations.setBlocking(
          enabled: true, duration: nil, scope: .server(v6ID)) == [v6ID: true])
      #expect(await operations.getBlockingStatus(scope: .all)[v6ID] == .success(.enabled))
    }
  }

  @Test(
    "a pause and resume on v5 through the poller keep the confirmed state",
    .enabled(if: IntegrationEnvironment.isSelected(.v5) && IntegrationEnvironment.isSelected(.v6))
  )
  func pauseAndResumeOnV5ThroughPollerKeepConfirmedState() async throws {
    try await withV5AndV6Servers { registry, connections, v5ID, v6ID in
      let operations = ServerOperator(registry: registry, connections: connections)
      let timer = TimerManager()
      let fixedInstant = ContinuousClock.now
      let poller = ServerStatusPoller(
        serverOperator: operations,
        networkInterface: MockLocalIPAddressResolver(),
        pollingInterval: 3600,
        defaultsSuite: TestDefaults.makeSuite(),
        scheduler: MockPollScheduler(),
        timerManager: timer,
        gravityUpdater: MockGravityUpdater(),
        sleep: { _ in },
        now: { fixedInstant }
      )
      var firedIDs: Set<UUID>?
      poller.onBlockingRestoredAutomatically = { firedIDs = $0 }

      await poller.applyBlockingChange(enabled: false, duration: 60, scope: .server(v5ID))

      guard case .disabled(.remaining) = poller.blockingStatuses[v5ID] else {
        Issue.record("expected v5 to be paused with a countdown")
        return
      }
      #expect(poller.blockingStatuses[v6ID] == .enabled)
      #expect(timer.isRunning)
      #expect(timer.totalDuration == 60)
      #expect(firedIDs == nil)

      await poller.applyBlockingChange(enabled: true, duration: nil, scope: .server(v5ID))

      #expect(poller.blockingStatuses[v5ID] == .enabled)
      #expect(timer.isRunning == false)
      #expect(firedIDs == nil)
    }
  }

  private func withV5AndV6Servers(
    _ operation:
      @MainActor (
        ServerRegistry, any ConnectionReading, UUID, UUID
      ) async throws -> Void
  ) async throws {
    try await withContext(.v5) { v5Context in
      v5Context.registerBlockingRestoration(enabled: true)
      try await withContext(.v6) { v6Context in
        v6Context.registerBlockingRestoration(enabled: true)
        let v5Credential = try await v5Context.cli.v5Token(on: v5Context.container)
        try await withIntegrationLifecycle { lifecycle, registry, keychain, defaults in
          defer {
            for id in registry.servers.map(\.id) {
              #expect(lifecycle.deleteServer(id: id))
            }
          }

          try await lifecycle.addServer(
            label: "v5 one-server pause",
            url: v5Context.config.url,
            credential: v5Credential
          )
          try await lifecycle.addServer(
            label: "v6 one-server pause",
            url: v6Context.config.url,
            credential: IntegrationEnvironment.v6Password
          )

          let v5Server = try #require(
            registry.servers.first { $0.kind == .pihole(.v5) })
          let v6Server = try #require(
            registry.servers.first { $0.kind == .pihole(.v6) })
          let connections = ConcreteConnectionStore(
            serversSuite: defaults, keychain: keychain)
          try await operation(registry, connections, v5Server.id, v6Server.id)
        }
      }
    }
  }
}

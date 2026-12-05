import Defaults
import Foundation
import HoleberryCoreTestSupport
import Testing

@testable import HoleberryCore

@MainActor
@Suite("DomainUnblockCoordinator policy")
struct DomainUnblockCoordinatorPolicyTests {
  private struct StubDomainUnblockPolicy: DomainUnblockPolicy {
    func identity(for domain: String) -> String {
      domain.lowercased()
    }

    func validatedIdentity(for domain: String) throws -> String {
      domain.lowercased()
    }

    func makeToken() -> String {
      "stub-token"
    }

    func comment(forToken token: String?) -> String {
      token ?? "stub-permanent"
    }

    func isOwned(_ entry: DomainEntry, by record: TempUnblockRecord) -> Bool {
      true
    }

    func shouldAdoptAfterFailedAdd(
      error: any Error, existing: DomainEntry, token: String, temporary: Bool
    ) -> Bool {
      false
    }

    func classifyExisting(
      _ entry: DomainEntry, token: String, record: TempUnblockRecord?, temporary: Bool
    ) -> ExistingClassification {
      .alreadyPresent(enabled: entry.enabled)
    }

    func removalOutcome(for error: any Error) -> RemovalOutcome {
      .retry
    }
  }

  @Test("The coordinator uses the injected policy's comment")
  func coordinatorUsesInjectedPolicy() async throws {
    // Pi-hole v6 would send "via holeberryapp.com / <UUID>" here.
    let mock = MockPiholeAPI(version: .v6)
    mock.addDomainStub = .success(.added)
    let suite = TestDefaults.makeSuite()
    let sleeper = SleepRecorder()
    defer { sleeper.cancelAll() }
    let tasks = TrackingTaskSpawner()
    let coordinator = DomainUnblockCoordinator(
      serverID: mock.id,
      connection: ServerConnection(client: mock),
      store: makeTestTempUnblockStore(suite: suite),
      policy: StubDomainUnblockPolicy(),
      retrySleep: { _ in },
      sleep: sleeper.sleep,
      spawner: tasks
    )
    defer { coordinator.stop() }
    coordinator.start()
    try await coordinator.unblockDomain("Example.COM", duration: 300)

    #expect(mock.addDomainCallCount == 1)
    #expect(mock.addDomainLastComment == "stub-token")
    #expect(
      Defaults[.tempUnblocks(for: mock.id, suite: suite)].first?.uuid == "stub-token",
      "The policy's token is also the record ID")

    // The parked expiry sleep keeps the record saved; cancel it and drain the task.
    await sleeper.nextSleep().cancel()
    await tasks.waitUntilIdle()
  }

  @Test("The coordinator uses the injected policy's ownership rule")
  func coordinatorUsesInjectedPolicyForExpiry() async throws {
    // Pi-hole v6 would report notOurs here, because the entry comment is not the record uuid.
    let mock = MockPiholeAPI(version: .v6)
    mock.getDomainsStub = .success([
      DomainEntry(id: 1, domain: "x.com", type: 0, comment: "foreign-comment", enabled: true)
    ])
    mock.getDomainStub = .success(
      DomainEntry(id: 1, domain: "x.com", type: 0, comment: "foreign-comment", enabled: true))
    mock.deleteDomainStub = .success(())
    let suite = TestDefaults.makeSuite()
    Defaults[.tempUnblocks(for: mock.id, suite: suite)] = [
      TempUnblockRecord(domain: "x.com", uuid: "record-uuid", startDateUTC: Date(), durationSeconds: 0.5)
    ]
    let tasks = TrackingTaskSpawner()
    let coordinator = DomainUnblockCoordinator(
      serverID: mock.id,
      connection: ServerConnection(client: mock),
      store: makeTestTempUnblockStore(suite: suite),
      policy: StubDomainUnblockPolicy(),
      retrySleep: { _ in },
      sleep: { _ in },
      spawner: tasks
    )
    coordinator.start()
    await tasks.waitUntilIdle()

    #expect(mock.deleteDomainCallCount == 1, "The stub owns the entry, so expiry must delete it")
    #expect(Defaults[.tempUnblocks(for: mock.id, suite: suite)].isEmpty)
    withExtendedLifetime(coordinator) {}
  }

  @Test("The coordinator uses the injected policy's removal error mapping")
  func coordinatorUsesInjectedPolicyForRemovalErrors() async throws {
    // Pi-hole would map 404 to alreadyGone and drop the record instead of retrying.
    let mock = MockPiholeAPI(version: .v6)
    mock.addDomainStub = .success(.added)
    mock.getDomainStub = .success(
      DomainEntry(id: 1, domain: "x.com", type: 0, comment: "stub-token", enabled: true))
    mock.deleteDomainStub = .failure(ServerError.server(404, "missing"))
    let suite = TestDefaults.makeSuite()
    let sleeper = SleepRecorder()
    defer { sleeper.cancelAll() }
    let tasks = TrackingTaskSpawner()
    let coordinator = DomainUnblockCoordinator(
      serverID: mock.id,
      connection: ServerConnection(client: mock),
      store: makeTestTempUnblockStore(suite: suite),
      policy: StubDomainUnblockPolicy(),
      retrySleep: { _ in },
      sleep: sleeper.sleep,
      spawner: tasks
    )
    defer { coordinator.stop() }
    try await coordinator.unblockDomain("x.com", duration: 0.5)

    // Resuming the expiry sleep runs the 404 delete, which the stub maps to retry.
    await sleeper.nextSleep().resume()
    let retry = await sleeper.nextSleep()
    #expect(mock.deleteDomainCallCount == 1)
    #expect(
      Defaults[.tempUnblocks(for: mock.id, suite: suite)].first?.pendingRemoval == true,
      "A retry keeps the record pending; alreadyGone would have dropped it")
    retry.cancel()
    await tasks.waitUntilIdle()
  }
}

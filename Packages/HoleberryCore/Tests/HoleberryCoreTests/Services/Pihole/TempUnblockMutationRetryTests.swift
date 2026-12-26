import Defaults
import Foundation
import HoleberryCoreTestSupport
import Testing

@testable import HoleberryCore

@MainActor
@Suite("Managed unblock mutation retries")
struct TempUnblockMutationRetryTests {
  private func makeCoordinator(
    service: MockPiholeAPI,
    version: PiholeVersion,
    suite: UserDefaults = TestDefaults.makeSuite(),
    retrySleep: @escaping @Sendable (Duration) async throws -> Void = { _ in },
    sleep: @escaping (TimeInterval) async throws -> Void = { _ in }
  ) -> DomainUnblockCoordinator {
    let connection = ServerConnection(client: service)
    let coordinator = DomainUnblockCoordinator(
      serverID: service.id,
      connection: connection,
      store: makeTestTempUnblockStore(suite: suite),
      policy: ConcreteDomainUnblockPolicyFactory().makePolicy(for: .pihole(version)),
      retrySleep: retrySleep,
      sleep: sleep
    )
    coordinator.start()
    return coordinator
  }

  @MainActor
  private final class Backoff {
    var durations: [Duration] = []
    var continuation: CheckedContinuation<Void, any Error>?

    func record(_ duration: Duration) {
      durations.append(duration)
    }

    func sleepIgnoringCancellation(_ duration: Duration) async throws {
      durations.append(duration)
      try await withCheckedThrowingContinuation { continuation = $0 }
    }

    func sleep(_ duration: Duration) async throws {
      durations.append(duration)
      try await withTaskCancellationHandler {
        try Task.checkCancellation()
        try await withCheckedThrowingContinuation { continuation = $0 }
      } onCancel: {
        Task { @MainActor in self.release(error: CancellationError()) }
      }
    }

    func release(error: (any Error)? = nil) {
      let pending = continuation
      continuation = nil
      if let error {
        pending?.resume(throwing: error)
      } else {
        pending?.resume()
      }
    }
  }

  @MainActor
  private final class SleepGate {
    private(set) var isWaiting = false
    private var continuation: CheckedContinuation<Void, any Error>?

    func wait() async throws {
      isWaiting = true
      try await withCheckedThrowingContinuation { continuation = $0 }
    }

    func release() {
      isWaiting = false
      let pending = continuation
      continuation = nil
      pending?.resume()
    }
  }

  @Test("One direct call exhausts three attempts and propagates the mutation error")
  func exhaustion() async throws {
    let raw = MockPiholeAPI()
    let failure = ServerError.network("mutation response lost")
    raw.addDomainStub = .failure(failure)
    raw.getDomainStub = .failure(ServerError.network("recovery read failed"))
    let suite = TestDefaults.makeSuite()
    let backoff = Backoff()
    let coordinator = makeCoordinator(
      service: raw,
      version: .v6,
      suite: suite,
      retrySleep: { duration in await backoff.record(duration) },
      sleep: { _ in Issue.record("Failed mutations must not schedule expiry") })

    await #expect(throws: failure) { try await coordinator.unblockDomain("Example.COM", duration: 300) }

    #expect(raw.addDomainCallCount == 3)
    #expect(raw.getDomainCallCount == 3)
    #expect(raw.addDomainLastDomain == "example.com")
    #expect(backoff.durations == [.seconds(1), .seconds(2)])
    // `?? nil` flattens `[String?].first` from `String??` to `String?`; it is not redundant.
    // swiftlint:disable:next redundant_nil_coalescing
    let token = try #require(raw.addDomainComments.first ?? nil)
    #expect(token.hasPrefix("via holeberryapp.com / "))
    #expect(UUID(uuidString: String(token.dropFirst("via holeberryapp.com / ".count))) != nil)
    #expect(raw.addDomainComments == [token, token, token])
    #expect(Defaults[.tempUnblocks(for: raw.id, suite: suite)].isEmpty)
  }

  @Test("A later attempt recovers a committed insert using the original request token")
  func committedInsertRecovery() async throws {
    let raw = MockPiholeAPI()
    let suite = TestDefaults.makeSuite()
    var committed: DomainEntry?
    raw.addDomainHandler = { domain, _, comment in
      if committed != nil { return .alreadyPresent }
      committed = DomainEntry(id: 1, domain: domain, type: 0, comment: comment, enabled: true)
      throw ServerError.network("insert committed but response lost")
    }
    raw.getDomainHandler = { _ in
      if raw.getDomainCallCount == 1 { throw ServerError.network("first recovery read failed") }
      return committed
    }
    let coordinator = makeCoordinator(
      service: raw, version: .v6, suite: suite, retrySleep: { _ in },
      sleep: { _ in throw CancellationError() })

    #expect(try await coordinator.unblockDomain("Example.COM", duration: 300) == .added)
    let records = Defaults[.tempUnblocks(for: raw.id, suite: suite)]
    let record = try #require(records.first)
    #expect(records.count == 1)
    #expect(raw.addDomainCallCount == 2)
    #expect(raw.getDomainCallCount == 2)
    #expect(raw.addDomainComments == [record.uuid, record.uuid])
    #expect(record.domain == "example.com")
    #expect(record.uuid == committed?.comment)

    #expect(try await coordinator.unblockDomain("example.com", duration: 600) == .renewed)
    #expect(raw.addDomainComments.last != raw.addDomainComments.first)
    let renewed = Defaults[.tempUnblocks(for: raw.id, suite: suite)]
    #expect(renewed.count == 1)
    #expect(renewed.first?.uuid == record.uuid)
    #expect(renewed.first?.durationSeconds == 600)
    #expect(try await coordinator.unblockDomain("example.com", duration: nil) == .promoted)
    #expect(Defaults[.tempUnblocks(for: raw.id, suite: suite)].isEmpty)
  }

  @Test("Nonretryable mutation errors propagate after one attempt")
  func nonretryable() async throws {
    let raw = MockPiholeAPI()
    let failure = ServerError.server(403, "forbidden")
    raw.addDomainStub = .failure(failure)
    let suite = TestDefaults.makeSuite()
    let coordinator = makeCoordinator(
      service: raw,
      version: .v6,
      suite: suite,
      retrySleep: { _ in Issue.record("Nonretryable errors must not back off") },
      sleep: { _ in Issue.record("Failed mutations must not schedule expiry") })

    await #expect(throws: failure) { try await coordinator.unblockDomain("example.com", duration: 300) }
    #expect(raw.addDomainCallCount == 1)
    #expect(raw.getDomainCallCount == 1)
    #expect(Defaults[.tempUnblocks(for: raw.id, suite: suite)].isEmpty)
  }

  @Test("Cancellation during mutation backoff prevents any later attempt")
  func cancellationInBackoff() async throws {
    let raw = MockPiholeAPI()
    raw.addDomainStub = .failure(ServerError.network("offline"))
    let suite = TestDefaults.makeSuite()
    let backoff = Backoff()
    let coordinator = makeCoordinator(
      service: raw, version: .v6, suite: suite, retrySleep: { try await backoff.sleep($0) },
      sleep: { _ in Issue.record("Failed mutations must not schedule expiry") })
    let unblock = Task { try await coordinator.unblockDomain("example.com", duration: 300) }
    await waitUntil { backoff.continuation != nil }
    unblock.cancel()

    await #expect(throws: CancellationError.self) { try await unblock.value }
    #expect(raw.addDomainCallCount == 1)
    #expect(raw.getDomainCallCount == 1)
    #expect(backoff.durations == [.seconds(1)])
    #expect(Defaults[.tempUnblocks(for: raw.id, suite: suite)].isEmpty)
    raw.addDomainStub = .success(.added)
    #expect(try await coordinator.unblockDomain("example.com", duration: nil) == .added)
    #expect(raw.addDomainCallCount == 2)
  }

  @Test("A cancelled call cannot mutate even if its backoff ignores cancellation")
  func cancellationBeforeNextAttempt() async throws {
    let raw = MockPiholeAPI()
    raw.addDomainStub = .failure(ServerError.network("offline"))
    let backoff = Backoff()
    let coordinator = makeCoordinator(
      service: raw, version: .v6, retrySleep: { try await backoff.sleepIgnoringCancellation($0) })
    let unblock = Task { try await coordinator.unblockDomain("example.com", duration: nil) }
    await waitUntil { backoff.continuation != nil }
    unblock.cancel()
    backoff.release()

    await #expect(throws: CancellationError.self) { try await unblock.value }
    #expect(raw.addDomainCallCount == 1)
  }

  @Test("The decorator releases its domain gate during mutation backoff")
  func releasesGateBetweenAttempts() async throws {
    let raw = MockPiholeAPI()
    raw.addDomainStubQueue = [.failure(ServerError.network("offline")), .success(.added)]
    let suite = TestDefaults.makeSuite()
    let record = TempUnblockRecord(
      domain: "example.com", uuid: "gate-record", startDateUTC: Date(), durationSeconds: 0.5)
    Defaults[.tempUnblocks(for: raw.id, suite: suite)] = [record]
    raw.getDomainsStub = .success([
      DomainEntry(id: 1, domain: "example.com", type: 0, comment: record.uuid)
    ])
    raw.getDomainStub = .success(
      DomainEntry(id: 1, domain: "example.com", type: 0, comment: record.uuid, enabled: true))
    let backoff = Backoff()
    let expiry = SleepGate()
    let coordinator = makeCoordinator(
      service: raw,
      version: .v6,
      suite: suite,
      retrySleep: { try await backoff.sleep($0) },
      sleep: { _ in try await expiry.wait() })
    // The restored record's expiry waits on the injected sleep until released.
    await waitUntil { expiry.isWaiting }

    let unblock = Task { try await coordinator.unblockDomain("example.com", duration: nil) }
    await waitUntil { backoff.continuation != nil }
    #expect(coordinator.domainWaiterCount(for: "example.com") == 0)
    #expect(raw.deleteDomainCallCount == 0, "The expiry removal must still be waiting")

    // If the unblock held the domain gate through its backoff, this removal would
    // queue; it reaches the server only because the gate was released.
    expiry.release()
    await waitUntil { raw.deleteDomainCallCount == 1 }
    #expect(raw.getDomainCallCount == 2, "The removal read the entry while the retry slept")
    #expect(raw.addDomainCallCount == 1, "The retry must still be in its backoff")
    #expect(Defaults[.tempUnblocks(for: raw.id, suite: suite)].isEmpty)
    backoff.release()

    #expect(try await unblock.value == .added)
    #expect(raw.addDomainCallCount == 2)
  }

  @Test("General add remains outside managed retry policy")
  func generalAddDoesNotRetry() async throws {
    let raw = MockPiholeAPI()
    let failure = ServerError.network("offline")
    raw.addDomainStub = .failure(failure)
    _ = makeCoordinator(
      service: raw,
      version: .v6,
      retrySleep: { _ in Issue.record("General adds must not use managed retries") })

    await #expect(throws: failure) { try await raw.addDomain("example.com", to: .allow, comment: "manual") }
    #expect(raw.addDomainCallCount == 1)
    #expect(raw.addDomainLastComment == "manual")
    #expect(raw.getDomainCallCount == 0)
  }
}

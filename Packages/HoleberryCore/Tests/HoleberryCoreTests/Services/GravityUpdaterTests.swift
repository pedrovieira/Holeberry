import Foundation
import HoleberryCoreTestSupport
import Testing

@testable import HoleberryCore

@MainActor
private final class RecheckLog {
  var delays: [TimeInterval] = []
}

@MainActor
@Suite("LiveGravityUpdater")
struct GravityUpdaterTests {
  private static let triggerTimeout: TimeInterval = 15 * 60
  private let serverOperator = MockServerOperator()
  private let watchdog = SleepRecorder()
  private let recheck = RecheckLog()

  /// The watchdog parks in `SleepRecorder`; the re-check returns at once.
  private func makeUpdater() -> LiveGravityUpdater {
    LiveGravityUpdater(
      serverOperator: serverOperator,
      sleep: { [watchdog, recheck] duration in
        if duration == Self.triggerTimeout {
          try await watchdog.sleep(duration)
        } else {
          recheck.delays.append(duration)
        }
      },
      gravityTriggerTimeout: Self.triggerTimeout
    )
  }

  // MARK: - updateAndWait()

  @Test("updateAndWait succeeds when last_update moved")
  func updateAndWaitSucceeded() async {
    let id = UUID()
    serverOperator.servers = [ServerConfig(id: id, url: "http://a.local", version: .v6)]
    let oldDate = Date(timeIntervalSince1970: 1_000)
    let newDate = Date(timeIntervalSince1970: 2_000)
    serverOperator.getQuerySummaryResponses = [
      [id: .success(QuerySummary(totalQueries: 1, totalBlocked: 0, gravityLastUpdated: oldDate))],
      [id: .success(QuerySummary(totalQueries: 1, totalBlocked: 0, gravityLastUpdated: newDate))]
    ]
    serverOperator.refreshBlocklistsStub = [id: .success(())]

    let updater = makeUpdater()
    let outcomes = await updater.updateAndWait(scope: .all)

    #expect(outcomes == [id: .succeeded])
    #expect(serverOperator.refreshBlocklistsCallCount == 1)
    #expect(updater.isUpdating == false)
    #expect(updater.completedAt[id] != nil)
    #expect(recheck.delays.isEmpty)
  }

  @Test("isUpdating stays true until updateAndWait finishes")
  func isUpdatingStaysTrueUntilFinished() async {
    let id = UUID()
    serverOperator.servers = [ServerConfig(id: id, url: "http://a.local", version: .v6)]
    serverOperator.getQuerySummaryResponses = [
      [
        id: .success(
          QuerySummary(totalQueries: 1, totalBlocked: 0, gravityLastUpdated: Date(timeIntervalSince1970: 1_000)))
      ],
      [
        id: .success(
          QuerySummary(totalQueries: 1, totalBlocked: 0, gravityLastUpdated: Date(timeIntervalSince1970: 2_000)))
      ]
    ]
    serverOperator.refreshBlocklistsStub = [id: .success(())]
    let updater = makeUpdater()

    // Runs during the post-trigger verification fetch.
    serverOperator.getQuerySummaryGate = {
      #expect(updater.isUpdating)
    }

    let outcomes = await updater.updateAndWait(scope: .all)

    #expect(outcomes == [id: .succeeded])
    #expect(updater.isUpdating == false)
  }

  @Test("isUpdating is true while the before-summary read waits")
  func isUpdatingDuringBeforeSummaryRead() async {
    let id = UUID()
    serverOperator.servers = [ServerConfig(id: id, url: "http://a.local", version: .v6)]
    serverOperator.getQuerySummaryResponses = [
      [
        id: .success(
          QuerySummary(totalQueries: 1, totalBlocked: 0, gravityLastUpdated: Date(timeIntervalSince1970: 1_000)))
      ]
    ]
    serverOperator.refreshBlocklistsStub = [id: .failure(.network("down"))]
    let updater = makeUpdater()
    let gate = CallGate()
    defer { gate.releaseAll() }
    serverOperator.getQuerySummaryGate = { await gate.wait() }

    let update = Task { await updater.updateAndWait(scope: .all) }
    await waitUntil { gate.waitingCount == 1 }
    #expect(updater.isUpdating)

    gate.releaseAll()
    let outcomes = await update.value
    #expect(outcomes == [id: .failed(.network("down"))])
    #expect(updater.isUpdating == false)
  }

  @Test("updateAndWait reports failure when the after-fetch and re-check fail")
  func unverifiableAfterFetchFails() async {
    let id = UUID()
    serverOperator.servers = [ServerConfig(id: id, url: "http://a.local", version: .v6)]
    let oldDate = Date(timeIntervalSince1970: 1_000)
    serverOperator.getQuerySummaryResponses = [
      [id: .success(QuerySummary(totalQueries: 1, totalBlocked: 0, gravityLastUpdated: oldDate))],
      [id: .failure(.network("offline"))],
      [id: .failure(.network("offline"))]
    ]
    serverOperator.refreshBlocklistsStub = [id: .success(())]

    let updater = makeUpdater()
    let outcomes = await updater.updateAndWait(scope: .all)

    guard case .failed(let error) = outcomes[id] else {
      Issue.record("expected a verification failure, got \(String(describing: outcomes[id]))")
      return
    }
    #expect(error == .network("Could not verify gravity update. Check the Pi-hole web interface"))
    #expect(updater.completedAt[id] == nil)
    #expect(recheck.delays == [2])
  }

  @Test("updateAndWait does not report noChange when both fetches fail")
  func bothFetchesFail() async {
    let id = UUID()
    serverOperator.servers = [ServerConfig(id: id, url: "http://a.local", version: .v6)]
    serverOperator.getQuerySummaryResponses = [
      [id: .failure(.network("offline"))],
      [id: .failure(.network("offline"))],
      [id: .failure(.network("offline"))]
    ]
    serverOperator.refreshBlocklistsStub = [id: .success(())]

    let updater = makeUpdater()
    let outcomes = await updater.updateAndWait(scope: .all)

    guard case .failed = outcomes[id] else {
      Issue.record("expected a verification failure, got \(String(describing: outcomes[id]))")
      return
    }
    #expect(recheck.delays == [2])
  }

  @Test("updateAndWait aborts a hung trigger at the watchdog deadline")
  func watchdogTimeout() async {
    let id = UUID()
    serverOperator.servers = [ServerConfig(id: id, url: "http://a.local", version: .v6)]
    let hungTrigger = SleepRecorder()
    serverOperator.refreshBlocklistsGate = { try? await hungTrigger.sleep(0) }
    let updater = makeUpdater()

    let update = Task { await updater.updateAndWait(scope: .all) }
    _ = await hungTrigger.nextSleep()
    let deadline = await watchdog.nextSleep()
    #expect(deadline.duration == 900)
    deadline.resume()
    let outcomes = await update.value

    guard case .failed(.unknown(let message)) = outcomes[id] else {
      Issue.record("expected a timeout failure, got \(String(describing: outcomes[id]))")
      return
    }
    #expect(message.hasPrefix("timed out after 15 minutes"))
    #expect(recheck.delays.isEmpty)
    #expect(updater.isUpdating == false)
    #expect(updater.completedAt[id] == nil)
  }

  @Test("updateAndWait reports noChange when last_update did not move")
  func noChange() async {
    let id = UUID()
    serverOperator.servers = [ServerConfig(id: id, url: "http://a.local", version: .v6)]
    let date = Date(timeIntervalSince1970: 1_000)
    // Third response feeds the delayed re-check.
    serverOperator.getQuerySummaryResponses = [
      [id: .success(QuerySummary(totalQueries: 1, totalBlocked: 0, gravityLastUpdated: date))],
      [id: .success(QuerySummary(totalQueries: 1, totalBlocked: 0, gravityLastUpdated: date))],
      [id: .success(QuerySummary(totalQueries: 1, totalBlocked: 0, gravityLastUpdated: date))]
    ]
    serverOperator.refreshBlocklistsStub = [id: .success(())]

    let updater = makeUpdater()
    let outcomes = await updater.updateAndWait(scope: .all)

    #expect(outcomes == [id: .noChange])
    #expect(updater.completedAt[id] == nil)
    #expect(recheck.delays == [2])
  }

  @Test("updateAndWait re-checks a stale after-fetch and succeeds on retry")
  func rechecksStaleAfterFetch() async {
    let id = UUID()
    serverOperator.servers = [ServerConfig(id: id, url: "http://a.local", version: .v6)]
    let oldDate = Date(timeIntervalSince1970: 1_000)
    let newDate = Date(timeIntervalSince1970: 2_000)
    // Immediate after-fetch can lag; the delayed re-check sees the new one.
    serverOperator.getQuerySummaryResponses = [
      [id: .success(QuerySummary(totalQueries: 1, totalBlocked: 0, gravityLastUpdated: oldDate))],
      [id: .success(QuerySummary(totalQueries: 1, totalBlocked: 0, gravityLastUpdated: oldDate))],
      [id: .success(QuerySummary(totalQueries: 1, totalBlocked: 0, gravityLastUpdated: newDate))]
    ]
    serverOperator.refreshBlocklistsStub = [id: .success(())]

    let updater = makeUpdater()
    let outcomes = await updater.updateAndWait(scope: .all)

    #expect(outcomes == [id: .succeeded])
    #expect(serverOperator.getQuerySummaryCallCount == 3)
    #expect(updater.completedAt[id] != nil)
    #expect(recheck.delays == [2])
  }

  @Test("updateAndWait reports failure")
  func reportsFailure() async {
    let id = UUID()
    serverOperator.servers = [ServerConfig(id: id, url: "http://a.local", version: .v6)]
    serverOperator.refreshBlocklistsStub = [id: .failure(.network("down"))]

    let updater = makeUpdater()
    let outcomes = await updater.updateAndWait(scope: .all)

    #expect(outcomes == [id: .failed(.network("down"))])
  }

  @Test("updateAndWait ignores a second trigger while running")
  func concurrentGuard() async {
    let id = UUID()
    serverOperator.servers = [ServerConfig(id: id, url: "http://a.local", version: .v6)]
    serverOperator.getQuerySummaryResponses = [
      [id: .success(QuerySummary(totalQueries: 1, totalBlocked: 0, gravityLastUpdated: nil))],
      [id: .success(QuerySummary(totalQueries: 1, totalBlocked: 0, gravityLastUpdated: Date()))]
    ]
    serverOperator.refreshBlocklistsStub = [id: .success(())]
    let updater = makeUpdater()

    // Hold the first update open; the second trigger arrives meanwhile.
    serverOperator.refreshBlocklistsGate = {
      let second = await updater.updateAndWait(scope: .all)
      #expect(second.isEmpty)
      #expect(updater.isUpdating)
    }

    let outcomes = await updater.updateAndWait(scope: .all)

    #expect(outcomes == [id: .succeeded])
    #expect(updater.isUpdating == false)
    #expect(serverOperator.refreshBlocklistsCallCount == 1)
  }

  @Test("A one-server update refreshes that server only")
  func oneServerUpdateRefreshesThatServerOnly() async {
    let idA = UUID()
    let idB = UUID()
    serverOperator.servers = [
      ServerConfig(id: idA, url: "http://a.local", version: .v6),
      ServerConfig(id: idB, url: "http://b.local", version: .v6)
    ]
    let oldDate = Date(timeIntervalSince1970: 1_000)
    let newDate = Date(timeIntervalSince1970: 2_000)
    serverOperator.getQuerySummaryResponses = [
      [idA: .success(QuerySummary(totalQueries: 1, totalBlocked: 0, gravityLastUpdated: oldDate))],
      [idA: .success(QuerySummary(totalQueries: 1, totalBlocked: 0, gravityLastUpdated: newDate))]
    ]
    serverOperator.refreshBlocklistsStub = [idA: .success(())]
    let updater = makeUpdater()

    let outcomes = await updater.updateAndWait(scope: .server(idA))

    #expect(outcomes == [idA: .succeeded])
    #expect(serverOperator.refreshBlocklistsLastScope == .server(idA))
    #expect(serverOperator.refreshBlocklistsCallCount == 1)
    #expect(serverOperator.getQuerySummaryCallCount == 2)
    #expect(serverOperator.getQuerySummaryLastScope == .server(idA))
    #expect(updater.updatingServerIDs.isEmpty)
  }

  @Test("A second update for a covered server reports that one runs")
  func secondUpdateForCoveredServerReportsRunning() async {
    let idA = UUID()
    let idB = UUID()
    serverOperator.servers = [
      ServerConfig(id: idA, url: "http://a.local", version: .v6),
      ServerConfig(id: idB, url: "http://b.local", version: .v6)
    ]
    let gate = CallGate()
    defer { gate.releaseAll() }
    serverOperator.refreshBlocklistsGate = { await gate.wait() }
    let updater = makeUpdater()

    let first = Task { await updater.updateAndWait(scope: .all) }
    await waitUntil { gate.waitingCount == 1 }

    #expect(updater.startUpdateIfIdle(scope: .server(idA)) == .alreadyRunning)

    gate.releaseAll()
    _ = await first.value
  }

  @Test("A second update for another server reports busy")
  func secondUpdateForAnotherServerReportsBusy() async {
    let idA = UUID()
    let idB = UUID()
    serverOperator.servers = [
      ServerConfig(id: idA, url: "http://a.local", version: .v6),
      ServerConfig(id: idB, url: "http://b.local", version: .v6)
    ]
    let gate = CallGate()
    defer { gate.releaseAll() }
    serverOperator.refreshBlocklistsGate = { await gate.wait() }
    let updater = makeUpdater()

    let first = Task { await updater.updateAndWait(scope: .server(idA)) }
    await waitUntil { gate.waitingCount == 1 }

    #expect(updater.startUpdateIfIdle(scope: .server(idB)) == .busy)
    #expect(updater.startUpdateIfIdle(scope: .all) == .busy)

    gate.releaseAll()
    _ = await first.value
  }

  @Test("An update reserves its servers before it suspends")
  func updateReservesServersBeforeSuspending() async {
    let idA = UUID()
    let idB = UUID()
    serverOperator.servers = [
      ServerConfig(id: idA, url: "http://a.local", version: .v6),
      ServerConfig(id: idB, url: "http://b.local", version: .v6)
    ]
    let gate = CallGate()
    defer { gate.releaseAll() }
    serverOperator.refreshBlocklistsGate = { await gate.wait() }
    let updater = makeUpdater()

    let first = updater.startUpdateIfIdle(scope: .all)
    guard case .started(let task) = first else {
      Issue.record("expected the first update to start")
      return
    }
    let second = updater.startUpdateIfIdle(scope: .all)
    #expect(second == .alreadyRunning)

    await waitUntil { gate.waitingCount == 1 }
    gate.releaseAll()
    _ = await task.value
  }

  @Test("An update of all servers waits for a one-server update and then runs")
  func allServersUpdateWaitsForOneServerUpdate() async {
    let idA = UUID()
    let idB = UUID()
    serverOperator.servers = [
      ServerConfig(id: idA, url: "http://a.local", version: .v6),
      ServerConfig(id: idB, url: "http://b.local", version: .v6)
    ]
    let oldDate = Date(timeIntervalSince1970: 1_000)
    let newDate = Date(timeIntervalSince1970: 2_000)
    let before: [UUID: Result<QuerySummary, ServerError>] = [
      idA: .success(QuerySummary(totalQueries: 1, totalBlocked: 0, gravityLastUpdated: oldDate)),
      idB: .success(QuerySummary(totalQueries: 1, totalBlocked: 0, gravityLastUpdated: oldDate))
    ]
    let after: [UUID: Result<QuerySummary, ServerError>] = [
      idA: .success(QuerySummary(totalQueries: 1, totalBlocked: 0, gravityLastUpdated: newDate)),
      idB: .success(QuerySummary(totalQueries: 1, totalBlocked: 0, gravityLastUpdated: newDate))
    ]
    serverOperator.getQuerySummaryResponses = [before, after, after, before, after]
    serverOperator.refreshBlocklistsStub = [idA: .success(()), idB: .success(())]
    let gate = CallGate()
    defer { gate.releaseAll() }
    serverOperator.refreshBlocklistsGate = { await gate.wait() }
    let updater = makeUpdater()

    let first = Task { await updater.updateAndWait(scope: .server(idA)) }
    await waitUntil { gate.waitingCount == 1 }
    let waiting = Task { await updater.updateAndWait(scope: .all) }
    await settle()

    gate.releaseAll()
    _ = await first.value
    let outcomes = await waiting.value

    #expect(outcomes == [idA: .succeeded, idB: .succeeded])
    #expect(serverOperator.refreshBlocklistsCallCount == 2)
    #expect(serverOperator.refreshBlocklistsLastScope == .all)
  }

  @Test("An update for an unknown server does nothing")
  func unknownServerDoesNothing() async {
    let id = UUID()
    serverOperator.servers = [ServerConfig(id: id, url: "http://a.local", version: .v6)]
    let updater = makeUpdater()

    #expect(await updater.updateAndWait(scope: .server(UUID())).isEmpty)
    #expect(serverOperator.refreshBlocklistsCallCount == 0)
  }

  @Test("updateAndWait ignores servers that report gravity as unsupported")
  func ignoresUnsupportedServers() async {
    let v6ID = UUID()
    let v5ID = UUID()
    serverOperator.servers = [
      ServerConfig(id: v6ID, url: "http://a.local", version: .v6),
      ServerConfig(id: v5ID, url: "http://b.local", version: .v5)
    ]
    let oldDate = Date(timeIntervalSince1970: 1_000)
    let newDate = Date(timeIntervalSince1970: 2_000)
    serverOperator.getQuerySummaryResponses = [
      [v6ID: .success(QuerySummary(totalQueries: 1, totalBlocked: 0, gravityLastUpdated: oldDate))],
      [v6ID: .success(QuerySummary(totalQueries: 1, totalBlocked: 0, gravityLastUpdated: newDate))]
    ]
    // Simulate an unsupported result slipping through the server operations.
    serverOperator.refreshBlocklistsStub = [
      v6ID: .success(()),
      v5ID: .failure(.unsupported("Gravity updates via API are not supported by Pi-hole v5"))
    ]

    let updater = makeUpdater()
    let outcomes = await updater.updateAndWait(scope: .all)

    #expect(outcomes == [v6ID: .succeeded])
    #expect(outcomes[v5ID] == nil)
  }

  @Test("prune drops completion records for removed servers")
  func pruneDropsRemovedServers() async {
    let kept = UUID()
    let removed = UUID()
    serverOperator.servers = [
      ServerConfig(id: kept, url: "http://a.local", version: .v6),
      ServerConfig(id: removed, url: "http://b.local", version: .v6)
    ]
    let oldDate = Date(timeIntervalSince1970: 1_000)
    let newDate = Date(timeIntervalSince1970: 2_000)
    serverOperator.getQuerySummaryResponses = [
      [
        kept: .success(QuerySummary(totalQueries: 1, totalBlocked: 0, gravityLastUpdated: oldDate)),
        removed: .success(QuerySummary(totalQueries: 1, totalBlocked: 0, gravityLastUpdated: oldDate))
      ],
      [
        kept: .success(QuerySummary(totalQueries: 1, totalBlocked: 0, gravityLastUpdated: newDate)),
        removed: .success(QuerySummary(totalQueries: 1, totalBlocked: 0, gravityLastUpdated: newDate))
      ]
    ]
    serverOperator.refreshBlocklistsStub = [kept: .success(()), removed: .success(())]

    let updater = makeUpdater()
    _ = await updater.updateAndWait(scope: .all)
    #expect(updater.completedAt[kept] != nil)
    #expect(updater.completedAt[removed] != nil)

    updater.prune(keeping: [kept])

    #expect(updater.completedAt[removed] == nil)
    #expect(updater.completedAt[kept] != nil)
  }
}

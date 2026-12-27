import Foundation
import HoleberryCore
import HoleberryCoreTestSupport
import Testing

@Suite("WidgetScopeStatus")
struct WidgetScopeStatusTests {
  private let checkedAt = Date(timeIntervalSince1970: 2_000)
  private let renderDate = Date(timeIntervalSince1970: 2_010)

  @Test func guidancePrefersEditWidgetOverSetupRequired() {
    let status = WidgetScopeStatus(
      snapshot: QueryStatisticsSnapshot(scope: .noTarget, setupRequired: true, observations: []),
      date: renderDate
    )

    #expect(status.guidance == .editWidget)
  }

  @Test func guidancePrefersSetupRequiredOverServerRemoved() {
    let removedScope = ServerScope.server(UUID())
    let setupStatus = WidgetScopeStatus(
      snapshot: QueryStatisticsSnapshot(scope: removedScope, setupRequired: true, observations: []),
      date: renderDate
    )
    let removedStatus = WidgetScopeStatus(
      snapshot: QueryStatisticsSnapshot(scope: removedScope, setupRequired: false, observations: []),
      date: renderDate
    )

    #expect(setupStatus.guidance == .setupRequired)
    #expect(removedStatus.guidance == .serverRemoved)
  }

  @Test func statusTextForAllAvailabilities() {
    let first = ServerConfig(label: "First", url: "https://first.example", version: .v6)
    let second = ServerConfig(label: "Second", url: "https://second.example", version: .v6)
    let allAvailable = WidgetScopeStatus(
      snapshot: snapshot(
        servers: [first],
        results: [first.id: .success(QuerySummary(totalQueries: 10, totalBlocked: 1))]
      ),
      date: renderDate
    )
    let someAvailable = WidgetScopeStatus(
      snapshot: snapshot(
        servers: [first, second],
        results: [
          first.id: .success(QuerySummary(totalQueries: 10, totalBlocked: 1)),
          second.id: .failure(.network("down"))
        ]
      ),
      date: renderDate
    )
    let noneAvailable = WidgetScopeStatus(
      snapshot: snapshot(
        servers: [first],
        results: [first.id: .failure(.network("down"))]
      ),
      date: renderDate
    )
    let notChecked = WidgetScopeStatus(
      snapshot: QueryStatisticsSnapshot(scope: .all, setupRequired: false, observations: []),
      date: renderDate
    )

    #expect(allAvailable.availability == .allAvailable)
    #expect(allAvailable.statusText == "All servers online")
    #expect(someAvailable.availability == .someAvailable)
    #expect(someAvailable.statusText == "Some servers unavailable")
    #expect(noneAvailable.availability == .noneAvailable)
    #expect(noneAvailable.statusText == "All servers unavailable")
    #expect(notChecked.availability == .notChecked)
    #expect(notChecked.statusText == "All servers")
  }

  @Test func scopedServerUsesItsDisplayName() {
    let server = ServerConfig(label: "Kitchen", url: "https://kitchen.example", version: .v6)
    let status = WidgetScopeStatus(
      snapshot: snapshot(
        scope: .server(server.id),
        servers: [server],
        results: [server.id: .success(QuerySummary(totalQueries: 20, totalBlocked: 2))]
      ),
      date: renderDate
    )

    #expect(status.isScopedToServer)
    #expect(status.selectedServerName == "Kitchen")
    #expect(status.statusText == "Kitchen")
  }

  @Test func updatedTextUsesFixedHourAndMinute() throws {
    let calendar = Calendar.autoupdatingCurrent
    let morning = try #require(
      calendar.date(from: DateComponents(year: 2026, month: 1, day: 15, hour: 9, minute: 34)))
    let midnight = try #require(
      calendar.date(from: DateComponents(year: 2026, month: 1, day: 15, hour: 0, minute: 5)))

    #expect(WidgetScopeStatus.updatedText(for: morning) == "Updated 09h34")
    #expect(WidgetScopeStatus.updatedText(for: midnight) == "Updated 00h05")
  }

  @Test func availabilityExpiresAtExactlySixtyMinutes() {
    let server = ServerConfig(label: "First", url: "https://first.example", version: .v6)
    let base = snapshot(
      servers: [server],
      results: [server.id: .success(QuerySummary(totalQueries: 10, totalBlocked: 1))]
    )

    let justInside = WidgetScopeStatus(snapshot: base, date: checkedAt.addingTimeInterval(3_599))
    let atBoundary = WidgetScopeStatus(snapshot: base, date: checkedAt.addingTimeInterval(3_600))

    #expect(justInside.availability == .allAvailable)
    #expect(atBoundary.availability == .notChecked)
  }

  private func snapshot(
    scope: ServerScope = .all,
    servers: [ServerConfig],
    results: [UUID: Result<QuerySummary, ServerError>]
  ) -> QueryStatisticsSnapshot {
    QueryStatisticsSnapshot(
      scope: scope,
      setupRequired: false,
      observations: ServerQueryObservation.make(
        servers: servers,
        results: results,
        checkedAt: checkedAt
      )
    )
  }
}

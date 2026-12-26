import Foundation
import HoleberryCore
import HoleberryCoreTestSupport
import Testing
import WidgetKit

@Suite("QueryStatisticsEntry")
@MainActor
struct QueryStatisticsEntryTests {
  private let checkedAt = Date(timeIntervalSince1970: 2_000)

  @Test func setupRequiredSuppressesSummaryAvailabilityAndCheckTime() {
    let server = makeServer()
    let entry = QueryStatisticsEntry(
      date: checkedAt,
      base: snapshot(
        servers: [server],
        results: [server.id: .success(QuerySummary(totalQueries: 200, totalBlocked: 50))],
        setupRequired: true
      )
    )

    #expect(entry.content == .setupRequired)
    #expect(entry.statusText == "All servers")
    #expect(entry.summary == nil)
    #expect(entry.lastCheckedAt == nil)
    #expect(entry.availability == .notChecked)
  }

  @Test func emptyConfigurationShowsNoServers() {
    let entry = QueryStatisticsEntry(
      date: checkedAt,
      base: QueryStatisticsSnapshot(scope: .all, setupRequired: false, observations: [])
    )

    #expect(entry.content == .noServers)
    #expect(entry.summary == nil)
    #expect(entry.lastCheckedAt == nil)
    #expect(entry.availability == .notChecked)
  }

  @Test func successfulBatchShowsLiveStatistics() throws {
    let server = makeServer()
    let entry = QueryStatisticsEntry(
      date: checkedAt.addingTimeInterval(10),
      base: snapshot(
        servers: [server],
        results: [server.id: .success(QuerySummary(totalQueries: 200, totalBlocked: 50))]
      )
    )

    #expect(entry.content == .statistics)
    #expect(entry.availability == .allAvailable)
    #expect(entry.statusText == "All servers online")
    #expect(entry.lastCheckedAt == checkedAt)
    let summary = try #require(entry.summary)
    #expect(summary.totalQueries == 200)
    #expect(summary.totalBlocked == 50)
    #expect(summary.blockedPercentage == 25)
  }

  @Test func partialFailureShowsOnlyTheHealthyServerCounts() throws {
    let first = makeServer(url: "http://first.local")
    let second = makeServer(url: "http://second.local")
    let entry = QueryStatisticsEntry(
      date: checkedAt.addingTimeInterval(10),
      base: snapshot(
        servers: [first, second],
        results: [
          first.id: .success(QuerySummary(totalQueries: 1_000, totalBlocked: 500)),
          second.id: .failure(.unauthorized)
        ]
      )
    )

    #expect(entry.content == .statistics)
    #expect(entry.availability == .someAvailable)
    #expect(entry.statusText == "Some servers unavailable")
    let summary = try #require(entry.summary)
    #expect(summary.totalQueries == 1_000)
    #expect(summary.totalBlocked == 500)
    #expect(summary.blockedPercentage == 50)
  }

  @Test func totalFailureShowsUnavailable() {
    let first = makeServer(url: "http://first.local")
    let second = makeServer(url: "http://second.local")
    let entry = QueryStatisticsEntry(
      date: checkedAt.addingTimeInterval(10),
      base: snapshot(
        servers: [first, second],
        results: [first.id: .failure(.network("down")), second.id: .failure(.unauthorized)]
      )
    )

    #expect(entry.content == .unavailable)
    #expect(entry.availability == .noneAvailable)
    #expect(entry.statusText == "All servers unavailable")
    #expect(entry.summary == nil)
    #expect(entry.lastCheckedAt == checkedAt)
  }

  @Test func zeroQueriesShowZeroedStatistics() throws {
    let server = makeServer()
    let entry = QueryStatisticsEntry(
      date: checkedAt.addingTimeInterval(10),
      base: snapshot(
        servers: [server],
        results: [server.id: .success(QuerySummary(totalQueries: 0, totalBlocked: 0))]
      )
    )

    #expect(entry.content == .statistics)
    let summary = try #require(entry.summary)
    #expect(summary.totalQueries == 0)
    #expect(summary.totalBlocked == 0)
    #expect(summary.blockedPercentage == 0)
  }

  @Test func blockRateFormatKeepsWholeNumbersOnlyForExactlyZeroAndOneHundred() {
    let locale = Locale(identifier: "en_US")
    let cases: [(QuerySummary, String)] = [
      (QuerySummary(totalQueries: 200, totalBlocked: 0), "0"),
      (QuerySummary(totalQueries: 0, totalBlocked: 0), "0"),
      (QuerySummary(totalQueries: 200, totalBlocked: 200), "100"),
      (QuerySummary(totalQueries: 200, totalBlocked: 50), "25.0"),
      (QuerySummary(totalQueries: 10_000, totalBlocked: 9_997), "100.0"),
      (QuerySummary(totalQueries: 10_000, totalBlocked: 4), "0.0")
    ]
    for (summary, expected) in cases {
      let formatted = summary.blockedPercentage.formatted(
        summary.blockRateFormat.locale(locale)
      )
      #expect(formatted == expected)
    }
  }

  @Test func accessibilityTextUsesWholePercentForZeroAndOneHundred() {
    let server = makeServer()
    let full = QueryStatisticsEntry(
      date: checkedAt.addingTimeInterval(10),
      base: snapshot(
        servers: [server],
        results: [server.id: .success(QuerySummary(totalQueries: 200, totalBlocked: 200))]
      )
    )
    let zero = QueryStatisticsEntry(
      date: checkedAt.addingTimeInterval(10),
      base: snapshot(
        servers: [server],
        results: [server.id: .success(QuerySummary(totalQueries: 200, totalBlocked: 0))]
      )
    )

    #expect(full.accessibilityText.contains(". 100 percent block rate"))
    #expect(zero.accessibilityText.contains(". 0 percent block rate"))
  }

  @Test func unavailableServersKeepTheirTypedFailure() throws {
    let first = makeServer(url: "http://first.local")
    let second = makeServer(url: "http://second.local")
    let entry = QueryStatisticsEntry(
      date: checkedAt,
      base: snapshot(
        servers: [first, second],
        results: [
          first.id: .success(QuerySummary(totalQueries: 10, totalBlocked: 1)),
          second.id: .failure(.missingCredential)
        ]
      )
    )

    let unavailable = try #require(entry.base.observations.last)
    #expect(unavailable.server == second)
    #expect(unavailable.state == .failure(.missingCredential, checkedAt: checkedAt))
  }

  @Test func failingBatchAfterSuccessRetainsNoCounts() throws {
    let server = makeServer()
    let success = QueryStatisticsEntry(
      date: checkedAt,
      base: snapshot(
        servers: [server],
        results: [server.id: .success(QuerySummary(totalQueries: 1_000, totalBlocked: 200))]
      )
    )
    #expect(try #require(success.summary).totalQueries == 1_000)

    let laterCheck = checkedAt.addingTimeInterval(15 * 60)
    let failure = QueryStatisticsEntry(
      date: laterCheck,
      base: snapshot(
        servers: [server],
        results: [server.id: .failure(.network("offline"))],
        checkedAt: laterCheck
      )
    )

    #expect(failure.summary == nil)
    #expect(failure.content == .unavailable)
    #expect(failure.availability == .noneAvailable)
    #expect(failure.lastCheckedAt == laterCheck)
  }

  @Test func configurationChangeHasNoOldObservations() {
    let first = makeServer(url: "http://first.local")
    let second = makeServer(url: "http://second.local")
    let entry = QueryStatisticsEntry(
      date: checkedAt,
      base: QueryStatisticsSnapshot(
        scope: .all,
        setupRequired: false,
        observations: ServerQueryObservation.make(
          servers: [first, second],
          results: [
            first.id: .success(QuerySummary(totalQueries: 100, totalBlocked: 10)),
            second.id: .success(QuerySummary(totalQueries: 100, totalBlocked: 10))
          ],
          checkedAt: nil
        )
      )
    )

    #expect(entry.base.observations.map(\.state) == [.notChecked, .notChecked])
    #expect(entry.content == .unavailable)
    #expect(entry.availability == .notChecked)
    #expect(entry.lastCheckedAt == nil)
    #expect(entry.statusText == "All servers")
  }

  @Test func footerOnlyEntriesPreserveTheBaseAndCheckTime() throws {
    let server = makeServer()
    let base = snapshot(
      servers: [server],
      results: [server.id: .success(QuerySummary(totalQueries: 300, totalBlocked: 30))]
    )
    let firstRender = QueryStatisticsEntry(date: checkedAt, base: base)
    let laterRender = QueryStatisticsEntry(date: checkedAt.addingTimeInterval(30 * 60), base: base)

    #expect(laterRender.base == firstRender.base)
    #expect(laterRender.lastCheckedAt == checkedAt)
    #expect(laterRender.date == checkedAt.addingTimeInterval(30 * 60))
    #expect(laterRender.availability == .allAvailable)
    let summary = try #require(laterRender.summary)
    #expect(summary.totalQueries == 300)
    #expect(summary.blockedPercentage == 10)
  }

  @Test func availabilityExpiresAtExactlySixtyMinutes() throws {
    let server = makeServer()
    let base = snapshot(
      servers: [server],
      results: [server.id: .success(QuerySummary(totalQueries: 10, totalBlocked: 1))]
    )

    let justInside = QueryStatisticsEntry(date: checkedAt.addingTimeInterval(3_599), base: base)
    #expect(justInside.availability == .allAvailable)

    let atBoundary = QueryStatisticsEntry(date: checkedAt.addingTimeInterval(3_600), base: base)
    #expect(atBoundary.availability == .notChecked)
    #expect(atBoundary.content == .statistics)
    #expect(atBoundary.lastCheckedAt == checkedAt)
    #expect(try #require(atBoundary.summary).totalQueries == 10)
  }

  @Test func expiredFailureBatchBecomesNotChecked() {
    let server = makeServer()
    let entry = QueryStatisticsEntry(
      date: checkedAt.addingTimeInterval(3_600),
      base: snapshot(
        servers: [server],
        results: [server.id: .failure(.network("down"))]
      )
    )

    #expect(entry.availability == .notChecked)
    #expect(entry.content == .unavailable)
    #expect(entry.lastCheckedAt == checkedAt)
  }

  @Test func futureRenderDatesAreNotFresh() throws {
    let server = makeServer()
    let base = snapshot(
      servers: [server],
      results: [server.id: .success(QuerySummary(totalQueries: 10, totalBlocked: 1))]
    )
    let entry = QueryStatisticsEntry(date: checkedAt.addingTimeInterval(-1), base: base)

    #expect(entry.availability == .notChecked)
    #expect(entry.content == .statistics)
    #expect(entry.lastCheckedAt == checkedAt)
    #expect(try #require(entry.summary).totalQueries == 10)
  }

  @Test func placeholderShowsSetupAndStatisticsPreviews() throws {
    let placeholder = QueryStatisticsEntry.placeholder(now: checkedAt, family: .systemMedium)
    #expect(placeholder.content == .statistics)
    #expect(placeholder.availability == .allAvailable)
    #expect(try #require(placeholder.summary).totalQueries == 184_200)
    #expect(placeholder.base.scope == .all)

    let scopedID = UUID()
    let scoped = QueryStatisticsEntry.placeholder(
      now: checkedAt,
      scope: .server(scopedID),
      family: .systemMedium
    )
    #expect(scoped.base.scope == .server(scopedID))
    #expect(scoped.base.servers.map(\.id) == [scopedID])
    #expect(scoped.content == .statistics)

    let setup = QueryStatisticsEntry.setupRequired(now: checkedAt)
    #expect(setup.content == .setupRequired)
    #expect(setup.base.observations.isEmpty)
  }

  @Test func placeholderHasQueryIntervals() throws {
    let placeholder = QueryStatisticsEntry.placeholder(now: checkedAt, family: .systemMedium)
    let intervals = try #require(placeholder.queryIntervals)
    #expect(intervals.intervals.count == 16)
    #expect(intervals.intervals.reduce(0) { $0 + $1.totalQueries } == 184_200)
    #expect(intervals.intervals.reduce(0) { $0 + $1.totalBlocked } == 31_200)

    let scoped = QueryStatisticsEntry.preview(
      for: ServerStatisticsServerEntity(
        id: UUID().uuidString,
        name: "Kitchen",
        detail: nil,
        resolution: .saved
      ),
      now: checkedAt,
      family: .systemMedium
    )
    #expect(scoped.queryIntervals == intervals)
  }

  @Test func setupAndEmptyHaveNoQueryIntervals() {
    #expect(QueryStatisticsEntry.setupRequired(now: checkedAt).queryIntervals == nil)
    #expect(QueryStatisticsEntry.empty(now: checkedAt).queryIntervals == nil)
  }

  @Test func entryDisplaysItsSnapshot() throws {
    let server = makeServer()
    let base = snapshot(
      servers: [server],
      results: [server.id: .success(QuerySummary(totalQueries: 400, totalBlocked: 100))]
    )
    let entry = QueryStatisticsEntry(date: checkedAt.addingTimeInterval(60), base: base)

    #expect(entry.content == .statistics)
    #expect(entry.statusText == "All servers online")
    #expect(entry.availability == .allAvailable)
    #expect(entry.lastCheckedAt == checkedAt)
    #expect(try #require(entry.summary).blockedPercentage == 25)
  }

  @Test func entryFreshnessUsesItsRenderDate() {
    let server = makeServer()
    let base = snapshot(
      servers: [server],
      results: [server.id: .success(QuerySummary(totalQueries: 40, totalBlocked: 4))]
    )
    let fresh = QueryStatisticsEntry(date: checkedAt.addingTimeInterval(3_599), base: base)
    let expired = QueryStatisticsEntry(date: checkedAt.addingTimeInterval(3_600), base: base)

    #expect(fresh.availability == .allAvailable)
    #expect(expired.availability == .notChecked)
    #expect(expired.content == .statistics)
    #expect(expired.lastCheckedAt == checkedAt)
  }

  // MARK: - Individual server scope

  @Test func individualSelectionShowsOnlyThatServersTotals() throws {
    let first = makeServer(label: "First", url: "http://first.local")
    let second = makeServer(label: "Second", url: "http://second.local")
    let entry = QueryStatisticsEntry(
      date: checkedAt.addingTimeInterval(10),
      base: snapshot(
        servers: [first, second],
        results: [
          first.id: .success(QuerySummary(totalQueries: 1_000, totalBlocked: 500)),
          second.id: .success(QuerySummary(totalQueries: 40, totalBlocked: 4))
        ],
        scope: .server(second.id)
      )
    )

    #expect(entry.content == .statistics)
    #expect(entry.isScopedToServer)
    #expect(entry.statusText == "Second")
    #expect(entry.availability == .allAvailable)
    let summary = try #require(entry.summary)
    #expect(summary.totalQueries == 40)
    #expect(summary.totalBlocked == 4)
    #expect(summary.blockedPercentage == 10)
  }

  @Test func individualSelectionKeepsTheUUIDAcrossRenameAndReorder() throws {
    let selectedID = UUID()
    let before = makeServer(id: selectedID, label: "Old name", url: "http://selected.local")
    let other = makeServer(label: "Other", url: "http://other.local")
    let renamed = makeServer(id: selectedID, label: "New name", url: "http://selected.local")

    let firstEntry = QueryStatisticsEntry(
      date: checkedAt,
      base: snapshot(
        servers: [before, other],
        results: [selectedID: .success(QuerySummary(totalQueries: 10, totalBlocked: 1))],
        scope: .server(selectedID)
      )
    )
    let secondEntry = QueryStatisticsEntry(
      date: checkedAt,
      base: snapshot(
        servers: [other, renamed],
        results: [
          selectedID: .success(QuerySummary(totalQueries: 10, totalBlocked: 1)),
          other.id: .success(QuerySummary(totalQueries: 90_000, totalBlocked: 80_000))
        ],
        scope: .server(selectedID)
      )
    )

    #expect(before == renamed)
    #expect(firstEntry.statusText == "Old name")
    #expect(secondEntry.statusText == "New name")
    #expect(try #require(secondEntry.summary).totalQueries == 10)
    #expect(try #require(secondEntry.summary).totalBlocked == 1)
  }

  @Test func removedSelectionNeverFallsBackToAggregate() {
    let saved = makeServer(label: "Kitchen")
    let removedID = UUID()
    let entry = QueryStatisticsEntry(
      date: checkedAt,
      base: QueryStatisticsSnapshot(
        scope: .server(removedID),
        setupRequired: false,
        observations: ServerQueryObservation.make(
          servers: [saved],
          results: [saved.id: .success(QuerySummary(totalQueries: 500, totalBlocked: 100))],
          checkedAt: checkedAt
        )
      )
    )

    #expect(entry.content == .serverRemoved)
    #expect(entry.statusText == "Server removed")
    #expect(entry.summary == nil)
    #expect(entry.base.observations.isEmpty)
    #expect(entry.accessibilityText == "Server removed. Edit widget to choose another server")
  }

  @Test func setupRequiredTakesPrecedenceOverARemovedSelection() {
    let entry = QueryStatisticsEntry(
      date: checkedAt,
      base: QueryStatisticsSnapshot(scope: .server(UUID()), setupRequired: true, observations: [])
    )

    #expect(entry.content == .setupRequired)
    #expect(entry.accessibilityText == "Open Holeberry to finish setup")
  }

  @Test func individualFailureKeepsTheNameAndUnavailableState() {
    let selected = makeServer(label: "Kitchen", url: "http://kitchen.local")
    let other = makeServer(label: "Office", url: "http://office.local")
    let entry = QueryStatisticsEntry(
      date: checkedAt.addingTimeInterval(10),
      base: snapshot(
        servers: [selected, other],
        results: [
          selected.id: .failure(.network("down")),
          other.id: .success(QuerySummary(totalQueries: 9_000, totalBlocked: 8_000))
        ],
        scope: .server(selected.id)
      )
    )

    #expect(entry.content == .unavailable)
    #expect(entry.statusText == "Kitchen")
    #expect(entry.availability == .noneAvailable)
    #expect(entry.summary == nil)
    #expect(entry.accessibilityText == "Kitchen. Unavailable. Statistics unavailable")
  }

  @Test func individualExpiredSuccessReportsAvailabilityNotChecked() throws {
    let server = makeServer(label: "Kitchen")
    let base = snapshot(
      servers: [server],
      results: [server.id: .success(QuerySummary(totalQueries: 200, totalBlocked: 50))],
      scope: .server(server.id)
    )
    let entry = QueryStatisticsEntry(date: checkedAt.addingTimeInterval(3_600), base: base)

    #expect(entry.content == .statistics)
    #expect(entry.availability == .notChecked)
    #expect(entry.statusText == "Kitchen")
    #expect(entry.availabilityAccessibilityText == "Availability not checked")
    #expect(entry.accessibilityText.contains("Kitchen. Availability not checked"))
    #expect(try #require(entry.summary).totalQueries == 200)
  }

  @Test func individualStatisticsAccessibilityIncludesNameAvailabilityAndCounts() throws {
    let server = makeServer(label: "Kitchen")
    let entry = QueryStatisticsEntry(
      date: checkedAt.addingTimeInterval(10),
      base: snapshot(
        servers: [server],
        results: [server.id: .success(QuerySummary(totalQueries: 200, totalBlocked: 50))],
        scope: .server(server.id)
      )
    )
    let summary = try #require(entry.summary)
    let percentage = summary.blockedPercentage.formatted(
      .number.precision(.fractionLength(1))
    )

    #expect(entry.accessibilityText.hasPrefix("Kitchen. Available. 24 hours. "))
    #expect(entry.accessibilityText.contains("\(percentage) percent block rate"))
    #expect(entry.accessibilityText.contains("\(summary.totalQueries.formatted(.number)) queries"))
    #expect(entry.accessibilityText.contains("\(summary.totalBlocked.formatted(.number)) blocked"))
  }

  @Test func aggregateAccessibilityKeepsTheExistingCopy() throws {
    let server = makeServer(label: "Kitchen")
    let entry = QueryStatisticsEntry(
      date: checkedAt.addingTimeInterval(10),
      base: snapshot(
        servers: [server],
        results: [server.id: .success(QuerySummary(totalQueries: 200, totalBlocked: 50))]
      )
    )

    #expect(entry.isScopedToServer == false)
    #expect(entry.selectedServerName == nil)
    #expect(entry.accessibilityText.hasPrefix("All servers online. 24 hours. "))
    #expect(entry.accessibilityText.contains("percent block rate"))
  }

  // MARK: - Medium accessibility

  @Test func accessibilityTextForFamilyUsesMediumTextOnlyForMedium() {
    let server = makeServer()
    let entry = QueryStatisticsEntry(
      date: checkedAt.addingTimeInterval(10),
      base: snapshot(
        servers: [server],
        results: [server.id: .success(QuerySummary(totalQueries: 200, totalBlocked: 50))]
      ),
      queryIntervals: nil
    )

    #expect(entry.accessibilityText(for: .systemSmall) == entry.accessibilityText)
    #expect(!entry.accessibilityText(for: .systemSmall).contains("Chart unavailable"))
    #expect(entry.accessibilityText(for: .systemMedium) == entry.mediumAccessibilityText)
  }

  @Test func mediumAccessibilityTextReportsUnavailableChart() {
    let server = makeServer()
    let entry = QueryStatisticsEntry(
      date: checkedAt.addingTimeInterval(10),
      base: snapshot(
        servers: [server],
        results: [server.id: .success(QuerySummary(totalQueries: 200, totalBlocked: 50))]
      ),
      queryIntervals: nil
    )

    #expect(entry.mediumAccessibilityText == entry.accessibilityText + ". Chart unavailable")
  }

  @Test func mediumAccessibilityTextReportsNoQueriesInChart() {
    let server = makeServer()
    let entry = QueryStatisticsEntry(
      date: checkedAt.addingTimeInterval(10),
      base: snapshot(
        servers: [server],
        results: [server.id: .success(QuerySummary(totalQueries: 200, totalBlocked: 50))]
      ),
      queryIntervals: QueryCountIntervals(intervals: [], resolution: .ninetyMinutes)
    )

    #expect(entry.mediumAccessibilityText == entry.accessibilityText + ". No queries in the chart")
  }

  @Test func mediumAccessibilityTextDescribesBusiestInterval() {
    let server = makeServer()
    let index = 11
    let entry = QueryStatisticsEntry(
      date: checkedAt.addingTimeInterval(10),
      base: snapshot(
        servers: [server],
        results: [server.id: .success(QuerySummary(totalQueries: 200, totalBlocked: 50))]
      ),
      queryIntervals: intervals(
        overrides: [
          index: QueryCountIntervals.Interval(totalQueries: 1_234, totalBlocked: 56)
        ],
        resolution: .ninetyMinutes
      )
    )
    let resolution = QueryCountIntervals.Resolution.ninetyMinutes
    let intervalHours = 24 / Double(resolution.intervalCount)
    let minutes = Int(intervalHours * 60)
    let startAge = (Double(resolution.intervalCount - index) * intervalHours).formatted(.number)
    let queries = 1_234.formatted(.number)
    let blocked = 56.formatted(.number)
    let expected =
      "Busiest \(minutes) minutes: \(queries) queries, \(blocked) blocked, "
      + "starting about \(startAge) hours before the last update"

    #expect(entry.mediumAccessibilityText == entry.accessibilityText + ". " + expected)
  }

  @Test func mediumAccessibilityTextTiePicksNewestInterval() {
    let server = makeServer()
    let newest = 12
    let entry = QueryStatisticsEntry(
      date: checkedAt.addingTimeInterval(10),
      base: snapshot(
        servers: [server],
        results: [server.id: .success(QuerySummary(totalQueries: 200, totalBlocked: 50))]
      ),
      queryIntervals: intervals(
        overrides: [
          3: QueryCountIntervals.Interval(totalQueries: 2_500, totalBlocked: 300),
          newest: QueryCountIntervals.Interval(totalQueries: 2_500, totalBlocked: 40)
        ],
        resolution: .ninetyMinutes
      )
    )
    let resolution = QueryCountIntervals.Resolution.ninetyMinutes
    let intervalHours = 24 / Double(resolution.intervalCount)
    let startAge = (Double(resolution.intervalCount - newest) * intervalHours).formatted(.number)
    let queries = 2_500.formatted(.number)
    let blocked = 40.formatted(.number)

    #expect(entry.mediumAccessibilityText.contains("\(queries) queries, \(blocked) blocked"))
    #expect(
      entry.mediumAccessibilityText.hasSuffix("starting about \(startAge) hours before the last update")
    )
  }

  @Test func mediumAccessibilityTextMatchesAccessibilityTextWhenStatisticsFail() {
    let server = makeServer()
    let entry = QueryStatisticsEntry(
      date: checkedAt.addingTimeInterval(10),
      base: snapshot(
        servers: [server],
        results: [server.id: .failure(.network("down"))]
      ),
      queryIntervals: intervals(
        overrides: [
          11: QueryCountIntervals.Interval(totalQueries: 1_234, totalBlocked: 56)
        ],
        resolution: .ninetyMinutes
      )
    )

    #expect(entry.content == .unavailable)
    #expect(entry.mediumAccessibilityText == entry.accessibilityText)
  }

  // MARK: - Large accessibility and rows

  @Test func serverRowsAreEmptyForOneServerAndInOrderForTwo() {
    let first = makeServer(label: "Living room", url: "http://living.local")
    let second = makeServer(label: "Office", url: "http://office.local")
    let one = QueryStatisticsEntry(
      date: checkedAt,
      base: snapshot(
        servers: [first],
        results: [first.id: .success(QuerySummary(totalQueries: 10, totalBlocked: 1))]
      )
    )
    let two = QueryStatisticsEntry(
      date: checkedAt,
      base: snapshot(
        servers: [first, second],
        results: [
          first.id: .success(QuerySummary(totalQueries: 10, totalBlocked: 1)),
          second.id: .success(QuerySummary(totalQueries: 20, totalBlocked: 2))
        ]
      )
    )
    let scoped = QueryStatisticsEntry(
      date: checkedAt,
      base: snapshot(
        servers: [first, second],
        results: [
          first.id: .success(QuerySummary(totalQueries: 10, totalBlocked: 1)),
          second.id: .success(QuerySummary(totalQueries: 20, totalBlocked: 2))
        ],
        scope: .server(second.id)
      )
    )

    #expect(one.serverRows.isEmpty)
    #expect(two.serverRows.map(\.server) == [first, second])
    #expect(scoped.serverRows.isEmpty)
  }

  @Test func busiestServerQueriesUsesOnlyRowsWithASummary() {
    let first = makeServer(label: "Living room", url: "http://living.local")
    let second = makeServer(label: "Office", url: "http://office.local")
    let partial = QueryStatisticsEntry(
      date: checkedAt,
      base: snapshot(
        servers: [first, second],
        results: [
          first.id: .success(QuerySummary(totalQueries: 121_600, totalBlocked: 20_900)),
          second.id: .failure(.network("down"))
        ]
      )
    )
    let zero = QueryStatisticsEntry(
      date: checkedAt,
      base: snapshot(
        servers: [first, second],
        results: [
          first.id: .success(QuerySummary(totalQueries: 0, totalBlocked: 0)),
          second.id: .success(QuerySummary(totalQueries: 0, totalBlocked: 0))
        ]
      )
    )
    let single = QueryStatisticsEntry(
      date: checkedAt,
      base: snapshot(
        servers: [first],
        results: [first.id: .success(QuerySummary(totalQueries: 121_600, totalBlocked: 20_900))]
      )
    )
    let busiest = QueryStatisticsEntry(
      date: checkedAt,
      base: snapshot(
        servers: [first, second],
        results: [
          first.id: .success(QuerySummary(totalQueries: 62_600, totalBlocked: 10_300)),
          second.id: .success(QuerySummary(totalQueries: 121_600, totalBlocked: 20_900))
        ]
      )
    )

    #expect(partial.busiestServerQueries == 121_600)
    #expect(zero.busiestServerQueries == 0)
    #expect(single.busiestServerQueries == 0)
    #expect(busiest.busiestServerQueries == 121_600)
  }

  @Test func largeAccessibilityTextListsRowsAndHourlyChart() {
    let first = makeServer(label: "Living room", url: "http://living.local")
    let second = makeServer(label: "Office", url: "http://office.local")
    let firstSummary = QuerySummary(totalQueries: 121_600, totalBlocked: 20_900)
    let secondSummary = QuerySummary(totalQueries: 62_600, totalBlocked: 10_300)
    let entry = QueryStatisticsEntry(
      date: checkedAt.addingTimeInterval(10),
      base: snapshot(
        servers: [first, second],
        results: [
          first.id: .success(firstSummary),
          second.id: .success(secondSummary)
        ]
      ),
      queryIntervals: intervals(
        overrides: [23: QueryCountIntervals.Interval(totalQueries: 1_234, totalBlocked: 56)],
        resolution: .hourly
      )
    )
    let expected = [
      entry.accessibilityText,
      rowText("Living room", firstSummary),
      rowText("Office", secondSummary),
      hourlyChartText(queries: 1_234, blocked: 56, startAgeHours: 1)
    ].joined(separator: ". ")

    #expect(entry.largeAccessibilityText == expected)
    #expect(entry.accessibilityText(for: .systemLarge) == expected)
  }

  @Test func largeAccessibilityTextMarksUnavailableRows() {
    let first = makeServer(label: "Living room", url: "http://living.local")
    let second = makeServer(label: "Office", url: "http://office.local")
    let firstSummary = QuerySummary(totalQueries: 121_600, totalBlocked: 20_900)
    let entry = QueryStatisticsEntry(
      date: checkedAt.addingTimeInterval(10),
      base: snapshot(
        servers: [first, second],
        results: [
          first.id: .success(firstSummary),
          second.id: .failure(.network("down"))
        ]
      ),
      queryIntervals: intervals(
        overrides: [23: QueryCountIntervals.Interval(totalQueries: 1_234, totalBlocked: 56)],
        resolution: .hourly
      )
    )
    let expected = [
      entry.accessibilityText,
      rowText("Living room", firstSummary),
      "Office: unavailable",
      hourlyChartText(queries: 1_234, blocked: 56, startAgeHours: 1)
    ].joined(separator: ". ")

    #expect(entry.largeAccessibilityText == expected)
  }

  @Test func largeAccessibilityTextReportsUnavailableChart() {
    let first = makeServer(label: "Living room", url: "http://living.local")
    let second = makeServer(label: "Office", url: "http://office.local")
    let firstSummary = QuerySummary(totalQueries: 121_600, totalBlocked: 20_900)
    let secondSummary = QuerySummary(totalQueries: 62_600, totalBlocked: 10_300)
    let entry = QueryStatisticsEntry(
      date: checkedAt.addingTimeInterval(10),
      base: snapshot(
        servers: [first, second],
        results: [
          first.id: .success(firstSummary),
          second.id: .success(secondSummary)
        ]
      ),
      queryIntervals: nil
    )
    let expected = [
      entry.accessibilityText,
      rowText("Living room", firstSummary),
      rowText("Office", secondSummary),
      "Chart unavailable"
    ].joined(separator: ". ")

    #expect(entry.largeAccessibilityText == expected)
  }

  @Test func largeAccessibilityTextMatchesAccessibilityTextWhenUnavailable() {
    let first = makeServer(label: "Living room", url: "http://living.local")
    let second = makeServer(label: "Office", url: "http://office.local")
    let entry = QueryStatisticsEntry(
      date: checkedAt.addingTimeInterval(10),
      base: snapshot(
        servers: [first, second],
        results: [
          first.id: .failure(.network("down")),
          second.id: .failure(.unauthorized)
        ]
      ),
      queryIntervals: intervals(
        overrides: [23: QueryCountIntervals.Interval(totalQueries: 1_234, totalBlocked: 56)],
        resolution: .hourly
      )
    )

    #expect(entry.content == .unavailable)
    #expect(entry.largeAccessibilityText == entry.accessibilityText)
  }

  @Test func largeAccessibilityTextUsesSingularHourForOneHour() {
    let server = makeServer(label: "Living room")
    let base = snapshot(
      servers: [server],
      results: [server.id: .success(QuerySummary(totalQueries: 200, totalBlocked: 50))]
    )
    let newest = QueryStatisticsEntry(
      date: checkedAt.addingTimeInterval(10),
      base: base,
      queryIntervals: intervals(
        overrides: [23: QueryCountIntervals.Interval(totalQueries: 1_234, totalBlocked: 56)],
        resolution: .hourly
      )
    )
    let older = QueryStatisticsEntry(
      date: checkedAt.addingTimeInterval(10),
      base: base,
      queryIntervals: intervals(
        overrides: [22: QueryCountIntervals.Interval(totalQueries: 1_234, totalBlocked: 56)],
        resolution: .hourly
      )
    )

    #expect(
      newest.largeAccessibilityText.hasSuffix(
        hourlyChartText(queries: 1_234, blocked: 56, startAgeHours: 1)
      )
    )
    #expect(
      older.largeAccessibilityText.hasSuffix(
        hourlyChartText(queries: 1_234, blocked: 56, startAgeHours: 2)
      )
    )
  }

  @Test func staleLargeEntryKeepsServerRowCounts() throws {
    let first = makeServer(label: "Living room", url: "http://living.local")
    let second = makeServer(label: "Office", url: "http://office.local")
    let firstSummary = QuerySummary(totalQueries: 121_600, totalBlocked: 20_900)
    let secondSummary = QuerySummary(totalQueries: 62_600, totalBlocked: 10_300)
    let base = snapshot(
      servers: [first, second],
      results: [
        first.id: .success(firstSummary),
        second.id: .success(secondSummary)
      ]
    )
    let entry = QueryStatisticsEntry(
      date: checkedAt.addingTimeInterval(3_600),
      base: base,
      queryIntervals: intervals(
        overrides: [23: QueryCountIntervals.Interval(totalQueries: 1_234, totalBlocked: 56)],
        resolution: .hourly
      )
    )

    #expect(entry.availability == .notChecked)
    #expect(entry.content == .statistics)
    #expect(entry.serverRows.count == 2)
    #expect(entry.serverRows[0].summary?.totalQueries == 121_600)
    #expect(entry.serverRows[1].summary?.totalQueries == 62_600)
    #expect(entry.largeAccessibilityText.contains(rowText("Living room", firstSummary)))
  }

  @Test func largePlaceholderHasTwoServersAndHourlyChartTotals() throws {
    let placeholder = QueryStatisticsEntry.placeholder(now: checkedAt, family: .systemLarge)

    #expect(placeholder.content == .statistics)
    #expect(placeholder.base.observations.count == 2)
    #expect(placeholder.base.servers.map(\.displayName) == ["Living room", "Office"])
    #expect(placeholder.serverRows.map(\.summary?.totalQueries) == [121_600, 62_600])
    #expect(placeholder.serverRows.map(\.summary?.totalBlocked) == [20_900, 10_300])
    let intervals = try #require(placeholder.queryIntervals)
    #expect(intervals.resolution == .hourly)
    #expect(intervals.intervals.count == 24)
    let summary = try #require(placeholder.summary)
    #expect(summary.totalQueries == 184_200)
    #expect(summary.totalBlocked == 31_200)
    #expect(intervals.intervals.reduce(0) { $0 + $1.totalQueries } == summary.totalQueries)
    #expect(intervals.intervals.reduce(0) { $0 + $1.totalBlocked } == summary.totalBlocked)
  }

  @Test func largePlaceholderForSelectedServerKeepsOneServer() throws {
    let id = UUID()
    let placeholder = QueryStatisticsEntry.placeholder(
      now: checkedAt,
      scope: .server(id),
      serverName: "Kitchen",
      family: .systemLarge
    )

    #expect(placeholder.base.observations.count == 1)
    #expect(placeholder.base.servers.map(\.id) == [id])
    #expect(placeholder.base.servers.map(\.displayName) == ["Kitchen"])
    let summary = try #require(placeholder.summary)
    #expect(summary.totalQueries == 184_200)
    #expect(summary.totalBlocked == 31_200)
  }

  private func rowText(_ name: String, _ summary: QuerySummary) -> String {
    let percentage = summary.blockedPercentage.formatted(summary.blockRateFormat)
    let queries = summary.totalQueries.formatted(.number)
    let blocked = summary.totalBlocked.formatted(.number)
    return "\(name): \(percentage) percent block rate, \(queries) queries, \(blocked) blocked"
  }

  private func hourlyChartText(queries: Int, blocked: Int, startAgeHours: Double) -> String {
    let startAge = startAgeHours.formatted(.number)
    let hourUnit = startAgeHours == 1 ? "hour" : "hours"
    return "Busiest hour: \(queries.formatted(.number)) queries, \(blocked.formatted(.number)) blocked, "
      + "starting about \(startAge) \(hourUnit) before the last update"
  }

  private func intervals(
    overrides: [Int: QueryCountIntervals.Interval],
    resolution: QueryCountIntervals.Resolution
  ) -> QueryCountIntervals {
    var values = Array(
      repeating: QueryCountIntervals.Interval(totalQueries: 0, totalBlocked: 0),
      count: resolution.intervalCount
    )
    for (index, interval) in overrides {
      values[index] = interval
    }
    return QueryCountIntervals(intervals: values, resolution: resolution)
  }

  private func makeServer(
    id: UUID = UUID(),
    label: String? = nil,
    url: String = "http://pihole.local",
    version: PiholeVersion = .v6
  ) -> ServerConfig {
    ServerConfig(id: id, label: label, url: url, version: version)
  }

  private func snapshot(
    servers: [ServerConfig],
    results: [UUID: Result<QuerySummary, ServerError>],
    checkedAt: Date? = nil,
    scope: ServerScope = .all,
    setupRequired: Bool = false
  ) -> QueryStatisticsSnapshot {
    QueryStatisticsSnapshot(
      scope: scope,
      setupRequired: setupRequired,
      observations: ServerQueryObservation.make(
        servers: servers,
        results: results,
        checkedAt: checkedAt ?? self.checkedAt
      )
    )
  }
}

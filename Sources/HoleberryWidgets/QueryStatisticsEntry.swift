import Foundation
import HoleberryCore
import WidgetKit

extension QuerySummary {
  /// Whole percent for exactly 0 or 100, otherwise one decimal place.
  var blockRateFormat: FloatingPointFormatStyle<Double> {
    if blockedPercentage == 0 || blockedPercentage == 100 {
      return .number.precision(.fractionLength(0))
    }
    return .number.precision(.fractionLength(1))
  }
}

/// One scoped query snapshot and its presentation at the timeline render date.
struct QueryStatisticsEntry: TimelineEntry, Sendable {
  enum Content: Equatable, Sendable {
    case setupRequired
    case noServers
    case unavailable
    case statistics
    case serverRemoved
    /// The stored selection cannot name a server; editing the widget fixes it.
    case editWidget
  }

  let date: Date
  let base: QueryStatisticsSnapshot
  var queryIntervals: QueryCountIntervals?

  /// Joint counts from the servers that succeeded in this batch.
  var summary: QuerySummary? {
    base.summary
  }

  /// One row per server when the widget shows more than one server.
  var serverRows: [ServerQueryObservation] {
    base.observations.count >= 2 ? base.observations : []
  }

  /// Highest query count among server rows that have a summary.
  var busiestServerQueries: Int {
    serverRows.compactMap { $0.summary?.totalQueries }.max() ?? 0
  }

  /// Completion time of this batch; nil before any check or during setup.
  var lastCheckedAt: Date? {
    base.lastCheckedAt
  }

  /// Availability for this entry's render date.
  var availability: QueryStatisticsAvailability {
    base.availability(at: date)
  }

  /// Whether this widget targets one selected server.
  var isScopedToServer: Bool {
    if case .server = base.scope { return true }
    return false
  }

  /// The selected server's current display name; nil for the aggregate scope.
  var selectedServerName: String? {
    guard isScopedToServer else { return nil }
    return base.servers.first?.displayName
  }

  /// Whether the stored selection cannot name any server, so no server may be
  /// contacted or displayed for it.
  var hasUnreadableSelection: Bool {
    base.scope == .noTarget
  }

  var content: Content {
    // Editing the widget is the only remedy for an unreadable selection, so it
    // outranks the setup guidance that storage alone would produce.
    if hasUnreadableSelection { return .editWidget }
    if base.setupRequired { return .setupRequired }
    guard !base.observations.isEmpty else {
      return isScopedToServer ? .serverRemoved : .noServers
    }
    return summary == nil ? .unavailable : .statistics
  }

  var statusText: String {
    if hasUnreadableSelection { return "No server selected" }
    if isScopedToServer {
      if let selectedServerName { return selectedServerName }
      return base.setupRequired ? "Server" : "Server removed"
    }
    switch availability {
    case .allAvailable: return "All servers online"
    case .someAvailable: return "Some servers unavailable"
    case .noneAvailable: return "All servers unavailable"
    case .notChecked: return "All servers"
    }
  }

  /// Availability wording for accessibility. The aggregate header already
  /// describes availability, but a single server's name does not.
  var availabilityAccessibilityText: String {
    switch availability {
    case .allAvailable: return "Available"
    case .someAvailable: return "Partially available"
    case .noneAvailable: return "Unavailable"
    case .notChecked: return "Availability not checked"
    }
  }

  /// VoiceOver text for the widget's current content.
  ///
  /// A single server includes its name and availability, so a failed or
  /// expired check is never announced as healthy.
  var accessibilityText: String {
    switch content {
    case .setupRequired:
      return "Open Holeberry to finish setup"
    case .noServers:
      return "Add a server in Holeberry"
    case .serverRemoved:
      return "Server removed. Edit widget to choose another server"
    case .editWidget:
      return "Edit widget to choose a server"
    case .statistics, .unavailable:
      break
    }

    var parts: [String] = []
    if isScopedToServer {
      if let selectedServerName { parts.append(selectedServerName) }
      parts.append(availabilityAccessibilityText)
    } else {
      parts.append(statusText)
    }
    if hasHealthyServer {
      parts.append("24 hours")
    }

    if let summary, content == .statistics {
      let percentage = summary.blockedPercentage.formatted(summary.blockRateFormat)
      parts.append("\(percentage) percent block rate")
      parts.append("\(summary.totalQueries.formatted(.number)) queries")
      parts.append("\(summary.totalBlocked.formatted(.number)) blocked")
      if let lastCheckedAt {
        parts.append(Self.updatedText(for: lastCheckedAt))
      }
    } else {
      parts.append("Statistics unavailable")
    }
    return parts.joined(separator: ". ")
  }

  /// VoiceOver text for the medium widget: the summary plus a one-line
  /// description of the chart.
  var mediumAccessibilityText: String {
    guard content == .statistics, summary != nil else {
      return accessibilityText
    }
    return accessibilityText + ". " + chartAccessibilityText
  }

  /// VoiceOver text for the large widget: the summary, one part per server
  /// row, and the chart description.
  var largeAccessibilityText: String {
    guard content == .statistics, summary != nil else {
      return accessibilityText
    }
    var parts = [accessibilityText]
    for row in serverRows {
      parts.append(Self.rowAccessibilityText(for: row))
    }
    parts.append(chartAccessibilityText)
    return parts.joined(separator: ". ")
  }

  /// VoiceOver text for the widget family.
  func accessibilityText(for family: WidgetFamily) -> String {
    switch family {
    case .systemMedium: return mediumAccessibilityText
    case .systemLarge: return largeAccessibilityText
    default: return accessibilityText
    }
  }

  private static func rowAccessibilityText(for observation: ServerQueryObservation) -> String {
    let name = observation.server.displayName
    guard let summary = observation.summary else {
      return "\(name): unavailable"
    }
    let percentage = summary.blockedPercentage.formatted(summary.blockRateFormat)
    let queries = summary.totalQueries.formatted(.number)
    let blocked = summary.totalBlocked.formatted(.number)
    return "\(name): \(percentage) percent block rate, \(queries) queries, \(blocked) blocked"
  }

  private var chartAccessibilityText: String {
    guard let queryIntervals else {
      return "Chart unavailable"
    }
    var busiest: (index: Int, interval: QueryCountIntervals.Interval)?
    for (index, interval) in queryIntervals.intervals.enumerated() {
      guard let current = busiest else {
        busiest = (index, interval)
        continue
      }
      if interval.totalQueries >= current.interval.totalQueries {
        busiest = (index, interval)
      }
    }
    guard let busiest, busiest.interval.totalQueries > 0 else {
      return "No queries in the chart"
    }
    let resolution = queryIntervals.resolution
    let intervalCount = resolution.intervalCount
    let intervalHours = resolution.intervalDuration / 3_600
    let startAgeHours = Double(intervalCount - busiest.index) * intervalHours
    let queries = busiest.interval.totalQueries.formatted(.number)
    let blocked = busiest.interval.totalBlocked.formatted(.number)
    let startAge = startAgeHours.formatted(.number)
    switch resolution {
    case .ninetyMinutes:
      let intervalMinutes = Int(intervalHours * 60)
      return "Busiest \(intervalMinutes) minutes: \(queries) queries, \(blocked) blocked, "
        + "starting about \(startAge) hours before the last update"
    case .hourly:
      let hourUnit = startAgeHours == 1 ? "hour" : "hours"
      return "Busiest hour: \(queries) queries, \(blocked) blocked, "
        + "starting about \(startAge) \(hourUnit) before the last update"
    }
  }

  /// Whether at least one server answered in the latest check.
  var hasHealthyServer: Bool {
    availability == .allAvailable || availability == .someAvailable
  }

  private static func updatedText(for date: Date) -> String {
    let components = Calendar.autoupdatingCurrent.dateComponents([.hour, .minute], from: date)
    return String(format: "Updated %02dh%02d", components.hour ?? 0, components.minute ?? 0)
  }

  static func placeholder(
    now: Date = Date(),
    scope: ServerScope = .all,
    serverName: String? = nil,
    family: WidgetFamily
  ) -> QueryStatisticsEntry {
    let observations: [ServerQueryObservation]
    if family == .systemLarge, scope == .all {
      let livingRoom = ServerConfig(
        id: UUID(),
        label: "Living room",
        url: "https://example.invalid",
        version: .v6
      )
      let office = ServerConfig(
        id: UUID(),
        label: "Office",
        url: "https://example.invalid",
        version: .v6
      )
      observations = ServerQueryObservation.make(
        servers: [livingRoom, office],
        results: [
          livingRoom.id: .success(QuerySummary(totalQueries: 121_600, totalBlocked: 20_900)),
          office.id: .success(QuerySummary(totalQueries: 62_600, totalBlocked: 10_300))
        ],
        checkedAt: now
      )
    } else {
      let server = ServerConfig(
        id: placeholderServerID(for: scope),
        label: serverName,
        url: "https://example.invalid",
        version: .v6
      )
      observations = ServerQueryObservation.make(
        servers: [server],
        results: [server.id: .success(QuerySummary(totalQueries: 184_200, totalBlocked: 31_200))],
        checkedAt: now
      )
    }
    return QueryStatisticsEntry(
      date: now,
      base: QueryStatisticsSnapshot(
        scope: scope,
        setupRequired: false,
        observations: observations
      ),
      queryIntervals: family == .systemLarge
        ? Self.placeholderHourlyQueryIntervals
        : Self.placeholderQueryIntervals
    )
  }

  static func setupRequired(now: Date = Date(), scope: ServerScope = .all) -> QueryStatisticsEntry {
    QueryStatisticsEntry(
      date: now,
      base: QueryStatisticsSnapshot(scope: scope, setupRequired: true, observations: [])
    )
  }

  /// An entry with no observations: no saved servers, or a removed selection.
  static func empty(now: Date = Date(), scope: ServerScope = .all) -> QueryStatisticsEntry {
    QueryStatisticsEntry(
      date: now,
      base: QueryStatisticsSnapshot(scope: scope, setupRequired: false, observations: [])
    )
  }

  /// A scoped placeholder must carry a matching server identifier, or snapshot
  /// normalization would filter its sample server away.
  private static func placeholderServerID(for scope: ServerScope) -> UUID {
    switch scope {
    case .all: return UUID()
    case .server(let id): return id
    case .noTarget: return UUID()
    }
  }

  private static let placeholderQueryIntervals = QueryCountIntervals(
    intervals: zip(
      [51, 40, 31, 31, 60, 97, 130, 143, 154, 142, 149, 162, 186, 202, 169, 95],
      [6, 5, 3, 4, 9, 12, 19, 28, 24, 19, 29, 28, 27, 41, 37, 21]
    ).map { pair in
      QueryCountIntervals.Interval(
        totalQueries: pair.0 * 100,
        totalBlocked: pair.1 * 100
      )
    },
    resolution: .ninetyMinutes
  )

  private static let placeholderHourlyQueryIntervals = QueryCountIntervals(
    intervals: zip(
      [
        38, 30, 24, 20, 18, 22, 34, 52, 68, 78, 84, 90,
        92, 88, 84, 86, 92, 98, 108, 122, 134, 138, 126, 116
      ],
      [
        5, 4, 3, 2, 2, 3, 5, 8, 11, 13, 14, 15,
        16, 14, 13, 14, 16, 17, 19, 22, 25, 27, 24, 20
      ]
    ).map { pair in
      QueryCountIntervals.Interval(
        totalQueries: pair.0 * 100,
        totalBlocked: pair.1 * 100
      )
    },
    resolution: .hourly
  )
}

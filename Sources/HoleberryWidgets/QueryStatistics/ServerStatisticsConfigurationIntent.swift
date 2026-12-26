import AppIntents
import Foundation
import WidgetKit

/// The widget's only setting: all saved servers, or one saved server.
struct ServerStatisticsConfigurationIntent: WidgetConfigurationIntent {
  static var title: LocalizedStringResource { "Query statistics" }

  @Parameter(title: "Server")
  var server: ServerStatisticsServerEntity?

  /// Absent configuration, including widgets installed before this setting
  /// existed, resolves to the aggregate choice.
  init() {
    server = .allServers
  }

  static var parameterSummary: some ParameterSummary {
    Summary("Statistics for \(\.$server)")
  }
}

// Keep App Intents preview construction in the widget target; the app compiles
// the entry separately to host SwiftUI previews without App Intents adapters.
extension QueryStatisticsEntry {
  /// Samples resolved choices; missing or unavailable choices show guidance.
  static func preview(
    for selection: ServerStatisticsServerEntity,
    now: Date = Date(),
    family: WidgetFamily
  ) -> QueryStatisticsEntry {
    switch selection.resolution {
    case .aggregate:
      return .placeholder(now: now, family: family)
    case .saved:
      return .placeholder(now: now, scope: selection.scope, serverName: selection.name, family: family)
    case .missing:
      return .empty(now: now, scope: selection.scope)
    case .unavailable:
      return .setupRequired(now: now, scope: selection.scope)
    case .unreadable:
      // No sample statistics: an unreadable selection has no server to sample.
      return .empty(now: now, scope: selection.scope)
    }
  }
}

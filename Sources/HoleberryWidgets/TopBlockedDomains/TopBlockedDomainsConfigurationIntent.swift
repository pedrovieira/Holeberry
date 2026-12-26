import AppIntents
import Foundation
import HoleberryCore
import WidgetKit

/// The widget's only setting: all saved servers, or one saved server.
struct TopBlockedDomainsConfigurationIntent: WidgetConfigurationIntent {
  static var title: LocalizedStringResource { "Top blocked domains" }

  @Parameter(title: "Server")
  var server: ServerStatisticsServerEntity?

  init() {
    server = .allServers
  }

  static var parameterSummary: some ParameterSummary {
    Summary("Top blocked domains for \(\.$server)")
  }
}

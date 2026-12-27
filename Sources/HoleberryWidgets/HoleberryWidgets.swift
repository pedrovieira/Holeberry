import SwiftUI
import WidgetKit

@main
struct HoleberryWidgets: WidgetBundle {
  var body: some Widget {
    ServerStatisticsGlanceWidget()
    TopBlockedDomainsWidget()
  }
}

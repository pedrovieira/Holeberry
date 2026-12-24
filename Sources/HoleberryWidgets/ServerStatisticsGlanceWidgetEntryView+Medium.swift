import HoleberryCore
import SwiftUI

private enum MediumLayout {
  static let leftColumnWidth: CGFloat = 126
  static let columnGap: CGFloat = 18
  static let headerGap: CGFloat = 10
  // These values put the bars on the numbers' baseline and the labels on the captions' baseline.
  static let axisGap: CGFloat = 5
  static let axisBottomInset: CGFloat = 1
}

extension ServerStatisticsGlanceWidgetEntryView {
  func mediumContent(scale: CGFloat) -> some View {
    VStack(alignment: .leading, spacing: 0) {
      header(scale: scale)
      if let summary = entry.summary {
        HStack(alignment: .top, spacing: MediumLayout.columnGap * scale) {
          statisticsDetails(
            summary,
            scale: scale,
            showsMetricMarkers: true,
            fillsHeight: true
          )
          .frame(width: MediumLayout.leftColumnWidth * scale, alignment: .topLeading)
          .frame(maxHeight: .infinity, alignment: .topLeading)
          mediumChart(scale: scale)
        }
        .padding(.top, MediumLayout.headerGap * scale)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
      }
    }
  }

  private func mediumChart(scale: CGFloat) -> some View {
    VStack(spacing: 0) {
      if let queryIntervals = entry.queryIntervals {
        QueryIntervalChart(intervals: queryIntervals, scale: scale)
          .frame(maxWidth: .infinity, maxHeight: .infinity)
        axisLabels(scale: scale)
          .padding(.top, MediumLayout.axisGap * scale)
          .padding(.bottom, MediumLayout.axisBottomInset * scale)
      } else {
        Text("Chart unavailable")
          .font(.system(size: 10 * scale, weight: .medium))
          .foregroundStyle(brand(.secondaryText))
          .lineLimit(1)
          .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .center)
      }
    }
    .frame(maxWidth: .infinity, maxHeight: .infinity)
  }

  private func axisLabels(scale: CGFloat) -> some View {
    HStack(spacing: 0) {
      Text("24h ago")
      Spacer(minLength: 0)
      Text("now")
    }
    .font(.system(size: 9 * scale, weight: .regular))
    .foregroundStyle(brand(.secondaryText))
    .lineLimit(1)
    .opacity(entry.hasHealthyServer ? 1 : 0)
    .accessibilityHidden(!entry.hasHealthyServer)
  }
}

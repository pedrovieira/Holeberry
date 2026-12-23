import HoleberryCore
import SwiftUI

struct QueryIntervalBar: Equatable {
  let totalHeight: CGFloat
  let blockedHeight: CGFloat

  static func bars(
    for intervals: QueryCountIntervals,
    chartHeight: CGFloat,
    minimumHeight: CGFloat
  ) -> [QueryIntervalBar] {
    let peak = intervals.intervals.map { $0.totalQueries }.max() ?? 0
    return intervals.intervals.map { interval in
      bar(for: interval, peak: peak, chartHeight: chartHeight, minimumHeight: minimumHeight)
    }
  }

  private static func bar(
    for interval: QueryCountIntervals.Interval,
    peak: Int,
    chartHeight: CGFloat,
    minimumHeight: CGFloat
  ) -> QueryIntervalBar {
    guard peak > 0 else {
      let blockedHeight = interval.totalBlocked > 0 ? minimumHeight : 0
      return QueryIntervalBar(totalHeight: minimumHeight, blockedHeight: blockedHeight)
    }

    let totalHeight = max(minimumHeight, chartHeight * CGFloat(interval.totalQueries) / CGFloat(peak))
    let blockedHeight: CGFloat
    if interval.totalBlocked > 0 {
      let scaledBlocked = chartHeight * CGFloat(interval.totalBlocked) / CGFloat(peak)
      blockedHeight = min(totalHeight, max(minimumHeight, scaledBlocked))
    } else {
      blockedHeight = 0
    }
    return QueryIntervalBar(totalHeight: totalHeight, blockedHeight: blockedHeight)
  }
}

private struct BarLayout {
  let barWidth: CGFloat
  let gap: CGFloat
  let cornerRadius: CGFloat
}

struct QueryIntervalChart: View {
  let intervals: QueryCountIntervals
  let scale: CGFloat

  @Environment(\.colorScheme) private var colorScheme

  private static let gapToBarWidth: CGFloat = 0.5
  private static let cornerRadiusToBarWidth: CGFloat = 0.25

  var body: some View {
    GeometryReader { proxy in
      let bars = QueryIntervalBar.bars(
        for: intervals,
        chartHeight: proxy.size.height,
        minimumHeight: scale
      )
      let layout = barLayout(width: proxy.size.width, count: bars.count)
      HStack(alignment: .bottom, spacing: layout.gap) {
        ForEach(bars.indices, id: \.self) { index in
          barView(bars[index], width: layout.barWidth, cornerRadius: layout.cornerRadius)
        }
      }
      .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
    }
  }

  private func barLayout(width: CGFloat, count: Int) -> BarLayout {
    guard count > 0, width > 0 else {
      return BarLayout(barWidth: 0, gap: 0, cornerRadius: 0)
    }
    let barCount = CGFloat(count)
    let barWidth = width / (barCount + (barCount - 1) * Self.gapToBarWidth)
    return BarLayout(
      barWidth: barWidth,
      gap: barWidth * Self.gapToBarWidth,
      cornerRadius: barWidth * Self.cornerRadiusToBarWidth
    )
  }

  private func barView(_ bar: QueryIntervalBar, width: CGFloat, cornerRadius: CGFloat) -> some View {
    let shape = RoundedRectangle(cornerRadius: cornerRadius)
    return ZStack(alignment: .bottom) {
      shape
        .fill(WidgetBrandColor.totalBar.color(for: colorScheme))
      shape
        .fill(WidgetBrandColor.blocked.color(for: colorScheme))
        .frame(height: bar.blockedHeight)
        .widgetAccentable()
    }
    .frame(width: width)
    .frame(height: bar.totalHeight)
    .clipShape(shape)
  }
}

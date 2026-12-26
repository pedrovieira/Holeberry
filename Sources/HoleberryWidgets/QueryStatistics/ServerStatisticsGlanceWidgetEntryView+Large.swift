import HoleberryCore
import SwiftUI

private enum LargeLayout {
  static let headerGap: CGFloat = 10
  static let chartGap: CGFloat = 12
  static let rowsGap: CGFloat = 8
  static let rowSpacing: CGFloat = 8
  static let rowLineGap: CGFloat = 5
  static let rowDotSize: CGFloat = 8
  static let rowDotGap: CGFloat = 5
  static let rowBarHeight: CGFloat = 5
  static let rowBarCornerRadius: CGFloat = 1.5
}

extension ServerStatisticsGlanceWidgetEntryView {
  func largeContent(scale: CGFloat) -> some View {
    VStack(alignment: .leading, spacing: 0) {
      header(scale: scale)
      if let summary = entry.summary {
        largeSummary(summary, scale: scale)
          .padding(.top, LargeLayout.headerGap * scale)
        chartArea(scale: scale)
          .padding(.top, LargeLayout.chartGap * scale)
        if !entry.serverRows.isEmpty {
          horizontalSeparator(scale: scale)
            .padding(.top, LargeLayout.rowsGap * scale)
          serverRows(scale: scale)
            .padding(.top, LargeLayout.rowsGap * scale)
        }
      }
    }
  }

  private func largeSummary(_ summary: QuerySummary, scale: CGFloat) -> some View {
    VStack(alignment: .leading, spacing: 0) {
      hero(summary, scale: scale)
      HStack(alignment: .lastTextBaseline, spacing: 0) {
        blockRateCaption(scale: scale)
        Spacer(minLength: 8 * scale)
        largeLegend(summary, scale: scale)
      }
      .padding(.top, -1 * scale)
    }
  }

  private func largeLegend(_ summary: QuerySummary, scale: CGFloat) -> some View {
    HStack(alignment: .lastTextBaseline, spacing: 12 * scale) {
      legendGroup(
        value: summary.totalQueries,
        suffix: " queries",
        valueColor: brand(.primaryText),
        markerColor: brand(.totalBar),
        scale: scale
      )
      legendGroup(
        value: summary.totalBlocked,
        suffix: " blocked",
        valueColor: brand(.blocked),
        markerColor: brand(.blocked),
        scale: scale
      )
    }
    .lineLimit(1)
    .minimumScaleFactor(0.8)
  }

  private func legendGroup(
    value: Int,
    suffix: String,
    valueColor: Color,
    markerColor: Color,
    scale: CGFloat
  ) -> some View {
    HStack(alignment: .lastTextBaseline, spacing: 4 * scale) {
      legendMarker(markerColor, scale: scale)
      HStack(alignment: .lastTextBaseline, spacing: 0) {
        compactCountText(value)
          .font(.system(size: 11 * scale, weight: .semibold))
          .foregroundStyle(valueColor)
        Text(verbatim: suffix)
          .font(.system(size: 10 * scale, weight: .regular))
          .foregroundStyle(brand(.secondaryText))
      }
    }
  }

  private func legendMarker(_ color: Color, scale: CGFloat) -> some View {
    Rectangle()
      .fill(color)
      .frame(width: 6 * scale, height: 6 * scale)
      .alignmentGuide(.lastTextBaseline) { dimensions in
        dimensions[.bottom] + 1 * scale
      }
  }

  private func serverRows(scale: CGFloat) -> some View {
    VStack(alignment: .leading, spacing: LargeLayout.rowSpacing * scale) {
      ForEach(entry.serverRows, id: \.server.id) { row in
        serverRow(row, scale: scale)
      }
    }
  }

  private func serverRow(_ row: ServerQueryObservation, scale: CGFloat) -> some View {
    VStack(alignment: .leading, spacing: LargeLayout.rowLineGap * scale) {
      serverRowHeader(row, scale: scale)
      if let summary = row.summary {
        serverRowBar(summary, scale: scale)
        serverRowCounts(summary, scale: scale)
      }
    }
  }

  private func serverRowHeader(_ row: ServerQueryObservation, scale: CGFloat) -> some View {
    HStack(alignment: .center, spacing: LargeLayout.rowDotGap * scale) {
      Circle()
        .fill(serverRowDotColor(row))
        .frame(width: LargeLayout.rowDotSize * scale, height: LargeLayout.rowDotSize * scale)
      Text(row.server.displayName)
        .font(.system(size: 11 * scale, weight: .semibold))
        .foregroundStyle(brand(.primaryText))
        .lineLimit(1)
        .truncationMode(.tail)
      Spacer(minLength: 0)
      if let summary = row.summary {
        serverRowBlockRate(summary, scale: scale)
      } else {
        Text("Unavailable")
          .font(.system(size: 10 * scale, weight: .medium))
          .foregroundStyle(brand(.secondaryText))
          .lineLimit(1)
          .fixedSize()
      }
    }
  }

  private func serverRowBlockRate(_ summary: QuerySummary, scale: CGFloat) -> some View {
    HStack(spacing: 0) {
      Text(summary.blockedPercentage, format: summary.blockRateFormat)
      Text(verbatim: "%")
    }
    .font(.system(size: 11 * scale, weight: .medium))
    .monospacedDigit()
    .foregroundStyle(brand(.primaryText))
    .lineLimit(1)
    .fixedSize()
  }

  private func serverRowBar(_ summary: QuerySummary, scale: CGFloat) -> some View {
    GeometryReader { proxy in
      let bar = QueryIntervalBar.bar(
        for: QueryCountIntervals.Interval(
          totalQueries: summary.totalQueries,
          totalBlocked: summary.totalBlocked
        ),
        peak: entry.busiestServerQueries,
        chartHeight: proxy.size.width,
        minimumHeight: scale
      )
      let shape = RoundedRectangle(cornerRadius: LargeLayout.rowBarCornerRadius * scale)
      ZStack(alignment: .leading) {
        shape
          .fill(brand(.totalBar))
        shape
          .fill(brand(.blocked))
          .frame(width: bar.blockedHeight)
          .widgetAccentable()
      }
      .frame(width: bar.totalHeight, height: LargeLayout.rowBarHeight * scale, alignment: .leading)
      .clipShape(shape)
    }
    .frame(height: LargeLayout.rowBarHeight * scale)
  }

  private func serverRowCounts(_ summary: QuerySummary, scale: CGFloat) -> some View {
    HStack(spacing: 0) {
      compactCountText(summary.totalQueries)
        .foregroundStyle(brand(.secondaryText))
      Text(verbatim: " queries · ")
        .foregroundStyle(brand(.secondaryText))
      compactCountText(summary.totalBlocked)
        .foregroundStyle(brand(.blocked))
      Text(verbatim: " blocked")
        .foregroundStyle(brand(.blocked))
    }
    .font(.system(size: 10 * scale, weight: .regular))
    .lineLimit(1)
    .minimumScaleFactor(0.8)
  }

  private func compactCountText(_ value: Int) -> Text {
    Text(value, format: .number.notation(.compactName).precision(.fractionLength(0...1)))
  }

  private func serverRowDotColor(_ row: ServerQueryObservation) -> Color {
    if entry.availability == .notChecked {
      return ServerStatusColor.inactive.color
    }
    switch row.state {
    case .success:
      return ServerStatusColor.healthy.color
    case .failure:
      return ServerStatusColor.offline.color
    case .notChecked:
      return ServerStatusColor.inactive.color
    }
  }
}

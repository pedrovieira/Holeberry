import Foundation
import HoleberryCore
import SwiftUI
import WidgetKit

struct ServerStatisticsGlanceWidgetEntryView: View {
  let entry: QueryStatisticsEntry
  let family: WidgetFamily

  @Environment(\.colorScheme) private var colorScheme

  private static let nominalCardSide: CGFloat = 160
  private static let largeNominalWidth: CGFloat = 342.5
  private static let contentInset: CGFloat = 17
  private static let bottomInset: CGFloat = 13
  private static let dividerSpacing: CGFloat = 5
  private static let middleGap: CGFloat = 8
  private static let unavailableText = "Statistics unavailable"

  var body: some View {
    GeometryReader { proxy in
      let scale = scale(for: proxy.size)
      content(scale: scale)
    }
    .containerBackground(for: .widget) {
      WidgetBrandColor.tileGradient(for: colorScheme)
    }
    .widgetURL(AppDeepLink.settingsURL)
    .accessibilityElement(children: .combine)
    .accessibilityLabel(entry.accessibilityText(for: family))
  }

  private func scale(for size: CGSize) -> CGFloat {
    switch family {
    case .systemMedium:
      return max(size.height / Self.nominalCardSide, 0.1)
    case .systemLarge:
      return max(size.width / Self.largeNominalWidth, 0.1)
    default:
      return max(size.width / Self.nominalCardSide, 0.1)
    }
  }

  @ViewBuilder
  private func content(scale: CGFloat) -> some View {
    switch entry.content {
    case .statistics:
      statisticsBody(scale: scale)
        .padding(.horizontal, Self.contentInset * scale)
        .padding(.top, Self.contentInset * scale)
        .padding(.bottom, (family == .systemLarge ? Self.contentInset : Self.bottomInset) * scale)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    case .setupRequired:
      guidance(.setupRequired, scale: scale)
    case .noServers:
      guidance(.noServers, scale: scale)
    case .serverRemoved:
      guidance(.serverRemoved, scale: scale)
    case .editWidget:
      guidance(.editWidget, scale: scale)
    case .unavailable:
      WidgetGuidanceView(title: Self.unavailableText, detail: nil, scale: scale)
        .overlay(alignment: .topLeading) {
          header(scale: scale)
            .padding(.horizontal, Self.contentInset * scale)
            .padding(.top, Self.contentInset * scale)
        }
    }
  }

  private func guidance(_ guidance: WidgetScopeStatus.Guidance, scale: CGFloat) -> some View {
    WidgetGuidanceView(title: guidance.title, detail: guidance.detail, scale: scale)
  }

  @ViewBuilder
  private func statisticsBody(scale: CGFloat) -> some View {
    switch family {
    case .systemMedium:
      mediumContent(scale: scale)
    case .systemLarge:
      largeContent(scale: scale)
    default:
      VStack(alignment: .leading, spacing: 0) {
        header(scale: scale)
        if let summary = entry.summary {
          statisticsContent(summary, scale: scale)
        }
      }
    }
  }

  func header(scale: CGFloat) -> some View {
    WidgetHeader(
      status: entry.status,
      trailingText: headerTrailingText,
      trailingWeight: usesMediumHeader ? .medium : .semibold,
      scale: scale
    )
  }

  @ViewBuilder
  private func statisticsContent(_ summary: QuerySummary, scale: CGFloat) -> some View {
    statisticsDetails(summary, scale: scale, showsMetricMarkers: false, fillsHeight: false)
    Spacer(minLength: 6 * scale)
    footer(scale: scale)
  }

  func statisticsDetails(
    _ summary: QuerySummary,
    scale: CGFloat,
    showsMetricMarkers: Bool,
    fillsHeight: Bool
  ) -> some View {
    VStack(alignment: .leading, spacing: 0) {
      hero(summary, scale: scale)
      blockRateCaption(scale: scale)
        .padding(.top, -1 * scale)
      if fillsHeight {
        Spacer(minLength: 0)
      }
      horizontalSeparator(scale: scale)
        .padding(.top, Self.dividerSpacing * scale)
      if fillsHeight {
        Spacer(minLength: 0)
      }
      metrics(summary, scale: scale, showsMetricMarkers: showsMetricMarkers)
        .padding(.top, Self.dividerSpacing * scale)
    }
  }

  func blockRateCaption(scale: CGFloat) -> some View {
    Text("block rate")
      .font(.system(size: 10 * scale, weight: .semibold))
      .foregroundStyle(brand(.secondaryText))
      .lineLimit(1)
  }

  func hero(_ summary: QuerySummary, scale: CGFloat) -> some View {
    HStack(alignment: .firstTextBaseline, spacing: 1 * scale) {
      Text(summary.blockedPercentage, format: summary.blockRateFormat)
        .font(.system(size: 42 * scale, weight: .regular))
        .foregroundStyle(brand(.primaryText))
        .lineLimit(1)
        .minimumScaleFactor(0.85)
      Text(verbatim: "%")
        .font(.system(size: 20 * scale, weight: .regular))
        .foregroundStyle(brand(.secondaryText))
        .lineLimit(1)
    }
  }

  private func metrics(
    _ summary: QuerySummary,
    scale: CGFloat,
    showsMetricMarkers: Bool
  ) -> some View {
    HStack(alignment: .center, spacing: 0) {
      metricColumn(
        value: summary.totalQueries,
        caption: "Queries",
        color: brand(.primaryText),
        scale: scale,
        marker: showsMetricMarkers ? brand(.totalBar) : nil
      )
      .frame(maxWidth: .infinity, alignment: .leading)

      Rectangle()
        .fill(brand(.divider))
        .frame(width: 0.5 * scale, height: 20 * scale)

      metricColumn(
        value: summary.totalBlocked,
        caption: "Blocked",
        color: brand(.blocked),
        scale: scale,
        marker: showsMetricMarkers ? brand(.blocked) : nil
      )
      .padding(.leading, Self.middleGap * scale)
      .frame(maxWidth: .infinity, alignment: .leading)
    }
  }

  private func metricColumn(
    value: Int,
    caption: String,
    color: Color,
    scale: CGFloat,
    marker: Color? = nil
  ) -> some View {
    VStack(alignment: .leading, spacing: 1 * scale) {
      Text(value, format: .number.notation(.compactName).precision(.fractionLength(0...1)))
        .font(.system(size: 13.5 * scale, weight: .medium))
        .foregroundStyle(color)
        .lineLimit(1)
        .minimumScaleFactor(0.8)
      if let marker {
        HStack(alignment: .center, spacing: 3 * scale) {
          Rectangle()
            .fill(marker)
            .frame(width: 6 * scale, height: 6 * scale)
          metricCaption(caption, scale: scale)
        }
      } else {
        metricCaption(caption, scale: scale)
      }
    }
  }

  private func metricCaption(_ caption: String, scale: CGFloat) -> some View {
    Text(caption)
      .font(.system(size: 10 * scale, weight: .regular))
      .foregroundStyle(brand(.secondaryText))
      .lineLimit(1)
  }

  func horizontalSeparator(scale: CGFloat) -> some View {
    Rectangle()
      .fill(brand(.divider))
      .frame(maxWidth: .infinity)
      .frame(height: 0.5 * scale)
  }

  @ViewBuilder
  private func footer(scale: CGFloat) -> some View {
    if let lastCheckedAt = entry.lastCheckedAt {
      Text(verbatim: WidgetFooter.text(observedAt: lastCheckedAt, renderedAt: entry.date))
        .font(.system(size: 9 * scale, weight: .medium))
        .foregroundStyle(brand(.secondaryText))
        .lineLimit(1)
        .multilineTextAlignment(.leading)
    }
  }

  func brand(_ color: WidgetBrandColor) -> Color {
    color.color(for: colorScheme)
  }

  private var usesMediumHeader: Bool {
    family == .systemMedium || family == .systemLarge
  }

  private var headerTrailingText: String? {
    if usesMediumHeader {
      guard let lastCheckedAt = entry.lastCheckedAt else { return nil }
      return WidgetFooter.text(observedAt: lastCheckedAt, renderedAt: entry.date)
    }
    return entry.hasHealthyServer ? "24h" : nil
  }
}

// The app target compiles this file only to preview the view above; Xcode
// cannot host previews in a macOS widget extension.
#if !HOLEBERRY_APP_TARGET
  private struct ServerStatisticsGlanceWidgetRootView: View {
    let entry: QueryStatisticsEntry
    @Environment(\.widgetFamily) private var family

    var body: some View {
      ServerStatisticsGlanceWidgetEntryView(entry: entry, family: family)
    }
  }

  struct ServerStatisticsGlanceWidget: Widget {
    // The Swift type was renamed; this kind is persisted for widgets that are
    // already installed, so it must not follow the type name.
    let kind = "AllServersWidget"

    var body: some WidgetConfiguration {
      AppIntentConfiguration(
        kind: kind,
        provider: QueryStatisticsProvider()
      ) { entry in
        ServerStatisticsGlanceWidgetRootView(entry: entry)
      }
      .configurationDisplayName("Query statistics")
      .description(
        "Block rate and query totals for the last 24 hours, for all Pi-hole servers or one selected server."
      )
      .supportedFamilies([.systemSmall, .systemMedium, .systemLarge])
      .contentMarginsDisabled()
    }
  }
#endif

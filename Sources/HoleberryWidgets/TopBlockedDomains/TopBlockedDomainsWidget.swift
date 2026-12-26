import Foundation
import HoleberryCore
import SwiftUI
import WidgetKit

struct TopBlockedDomainsEntryView: View {
  let entry: TopBlockedDomainsEntry
  let family: WidgetFamily

  @Environment(\.colorScheme) private var colorScheme

  private static let nominalCardSide: CGFloat = 160
  private static let largeNominalWidth: CGFloat = 342.5
  private static let contentInset: CGFloat = 17
  private static let bottomInset: CGFloat = 15
  private static let headerGap: CGFloat = 10
  private static let captionHeight: CGFloat = 12
  private static let unavailableText = "Statistics unavailable"
  private static let domainsHiddenText = "Domains hidden by Pi-hole settings"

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
    case .guidance(let guidance):
      WidgetGuidanceView(title: guidance.title, detail: guidance.detail, scale: scale)
    case .unavailable:
      guidanceWithHeader(title: Self.unavailableText, scale: scale)
    case .domainsHidden:
      guidanceWithHeader(title: Self.domainsHiddenText, scale: scale)
    case .nothingBlocked:
      nothingBlockedContent(scale: scale)
        .padding(.horizontal, Self.contentInset * scale)
        .padding(.top, Self.contentInset * scale)
        .padding(.bottom, Self.bottomInset * scale)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    case .list:
      listContent(scale: scale)
        .padding(.horizontal, Self.contentInset * scale)
        .padding(.top, Self.contentInset * scale)
        .padding(.bottom, Self.bottomInset * scale)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }
  }

  private func guidanceWithHeader(title: String, scale: CGFloat) -> some View {
    WidgetGuidanceView(title: title, detail: nil, scale: scale)
      .overlay(alignment: .topLeading) {
        header(scale: scale)
          .padding(.horizontal, Self.contentInset * scale)
          .padding(.top, Self.contentInset * scale)
      }
  }

  @ViewBuilder
  private func listContent(scale: CGFloat) -> some View {
    switch family {
    case .systemMedium:
      mediumContent(scale: scale)
    case .systemLarge:
      largeContent(scale: scale)
    default:
      mediumContent(scale: scale)
    }
  }

  private func nothingBlockedContent(scale: CGFloat) -> some View {
    VStack(alignment: .leading, spacing: 0) {
      header(scale: scale)
      captionLine(scale: scale)
        .padding(.top, Self.headerGap * scale)
      Text("Nothing blocked in 24h")
        .font(.system(size: 10 * scale, weight: .medium))
        .foregroundStyle(brand(.secondaryText))
        .lineLimit(1)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .center)
    }
  }

  func header(scale: CGFloat) -> some View {
    WidgetHeader(
      status: entry.status,
      trailingText: headerTrailingText,
      trailingWeight: .medium,
      scale: scale
    )
  }

  func captionLine(scale: CGFloat) -> some View {
    HStack(alignment: .firstTextBaseline, spacing: 0) {
      captionLeft(scale: scale)
        .lineLimit(1)
        .minimumScaleFactor(0.8)
      Spacer(minLength: 4 * scale)
      captionRight(scale: scale)
        .lineLimit(1)
        .fixedSize()
    }
    .frame(height: Self.captionHeight * scale)
  }

  private func captionLeft(scale: CGFloat) -> some View {
    HStack(alignment: .firstTextBaseline, spacing: 0) {
      Text("top blocked domains")
        .font(.system(size: 10 * scale, weight: .semibold))
        .foregroundStyle(brand(.secondaryText))
      if let captionNote = entry.captionNote {
        Text(verbatim: " · \(captionNote)")
          .font(.system(size: 10 * scale, weight: .regular))
          .foregroundStyle(brand(.secondaryText))
      }
    }
  }

  private func captionRight(scale: CGFloat) -> some View {
    HStack(alignment: .firstTextBaseline, spacing: 0) {
      Text(
        entry.topBlocked?.totalBlocked ?? 0,
        format: .number.notation(.compactName).precision(.fractionLength(0...1))
      )
      .font(.system(size: 11 * scale, weight: .semibold))
      .foregroundStyle(brand(.blocked))
      Text(verbatim: " blocked in 24h")
        .font(.system(size: 10 * scale, weight: .regular))
        .foregroundStyle(brand(.secondaryText))
    }
  }

  private var headerTrailingText: String? {
    guard let lastCheckedAt = entry.status.lastCheckedAt else { return nil }
    return WidgetFooter.text(observedAt: lastCheckedAt, renderedAt: entry.date)
  }

  func brand(_ color: WidgetBrandColor) -> Color {
    color.color(for: colorScheme)
  }
}

// The app target compiles this file only to preview the view above; Xcode
// cannot host previews in a macOS widget extension.
#if !HOLEBERRY_APP_TARGET
  private struct TopBlockedDomainsWidgetRootView: View {
    let entry: TopBlockedDomainsEntry
    @Environment(\.widgetFamily) private var family

    var body: some View {
      TopBlockedDomainsEntryView(entry: entry, family: family)
    }
  }

  struct TopBlockedDomainsWidget: Widget {
    // macOS stores this kind for placed widgets, so it must not change, even if
    // the type is renamed.
    let kind = "TopBlockedDomainsWidget"

    var body: some WidgetConfiguration {
      AppIntentConfiguration(
        kind: kind,
        provider: TopBlockedDomainsProvider()
      ) { entry in
        TopBlockedDomainsWidgetRootView(entry: entry)
      }
      .configurationDisplayName("Top blocked domains")
      .description(
        "The domains blocked most in the last 24 hours, for all Pi-hole servers or one selected server."
      )
      .supportedFamilies([.systemMedium, .systemLarge])
      .contentMarginsDisabled()
    }
  }
#endif

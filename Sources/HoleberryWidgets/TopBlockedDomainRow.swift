import HoleberryCore
import SwiftUI

/// Row geometry shared by the medium and large layouts.
enum TopBlockedDomainsLayout {
  static let rowHeight: CGFloat = 14
  static let countFontSize: CGFloat = 11
  static let countWidth: CGFloat = 34
  static let countMinimumScaleFactor: CGFloat = 0.8
  static let countFormat = IntegerFormatStyle<Int>.number
    .notation(.compactName)
    .precision(.fractionLength(0...1))

  static func rowPitch(areaHeight: CGFloat, capacity: Int) -> CGFloat {
    guard capacity > 1 else { return 0 }
    return max(0, (areaHeight - rowHeight) / CGFloat(capacity - 1))
  }

  static func barWidth(count: Int, peak: Int, available: CGFloat, minimum: CGFloat) -> CGFloat {
    guard peak > 0, count > 0 else { return minimum }
    return max(available * CGFloat(count) / CGFloat(peak), minimum)
  }
}

/// One ranked blocked domain: rank, domain, bar, and count.
struct TopBlockedDomainRow: View {
  let rank: Int
  let domain: BlockedDomainCount
  let peak: Int
  let rankWidth: CGFloat
  let scale: CGFloat

  @Environment(\.colorScheme) private var colorScheme

  private static let domainWidth: CGFloat = 164
  private static let barGap: CGFloat = 8
  private static let countGap: CGFloat = 4
  private static let barHeight: CGFloat = 5
  private static let barCornerRadius: CGFloat = 1.5

  var body: some View {
    HStack(alignment: .center, spacing: 0) {
      Text(verbatim: "\(rank)")
        .font(.system(size: 10 * scale, weight: .regular))
        .monospacedDigit()
        .foregroundStyle(brand(.secondaryText))
        .lineLimit(1)
        .frame(width: rankWidth * scale, alignment: .leading)
      Text(verbatim: domain.domain)
        .font(.system(size: 11 * scale, weight: .medium))
        .foregroundStyle(brand(.primaryText))
        .lineLimit(1)
        .truncationMode(.head)
        .frame(width: Self.domainWidth * scale, alignment: .leading)
      bar
        .padding(.leading, Self.barGap * scale)
        .padding(.trailing, Self.countGap * scale)
        .frame(maxWidth: .infinity, alignment: .leading)
      count
        .frame(width: TopBlockedDomainsLayout.countWidth * scale, alignment: .trailing)
    }
    .frame(height: TopBlockedDomainsLayout.rowHeight * scale)
  }

  private var bar: some View {
    GeometryReader { proxy in
      let width = TopBlockedDomainsLayout.barWidth(
        count: domain.count,
        peak: peak,
        available: proxy.size.width,
        minimum: scale
      )
      RoundedRectangle(cornerRadius: Self.barCornerRadius * scale)
        .fill(brand(.blocked))
        .frame(width: width, height: Self.barHeight * scale)
        .widgetAccentable()
    }
    .frame(height: Self.barHeight * scale)
  }

  private var count: some View {
    Text(domain.count, format: TopBlockedDomainsLayout.countFormat)
      .font(.system(size: TopBlockedDomainsLayout.countFontSize * scale, weight: .medium))
      .monospacedDigit()
      .foregroundStyle(brand(.primaryText))
      .lineLimit(1)
      .minimumScaleFactor(TopBlockedDomainsLayout.countMinimumScaleFactor)
  }

  private func brand(_ color: WidgetBrandColor) -> Color {
    color.color(for: colorScheme)
  }
}

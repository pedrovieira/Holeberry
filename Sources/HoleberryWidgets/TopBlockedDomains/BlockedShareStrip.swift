import SwiftUI

/// Two-segment bar showing the top domains' share of all blocked queries.
struct BlockedShareStrip: View {
  let topSharePercent: Int
  let showsOther: Bool
  let scale: CGFloat

  @Environment(\.colorScheme) private var colorScheme

  private static let height: CGFloat = 5
  private static let cornerRadius: CGFloat = 1.5
  private static let gap: CGFloat = 1.5

  var body: some View {
    GeometryReader { proxy in
      let gap = showsOther ? Self.gap * scale : 0
      let usableWidth = max(proxy.size.width - gap, 0)
      let topWidth = usableWidth * CGFloat(topSharePercent) / 100
      HStack(spacing: gap) {
        RoundedRectangle(cornerRadius: Self.cornerRadius * scale)
          .fill(brand(.blocked))
          .frame(width: topWidth)
          .widgetAccentable()
        if showsOther {
          RoundedRectangle(cornerRadius: Self.cornerRadius * scale)
            .fill(brand(.totalBar))
            .frame(width: usableWidth - topWidth)
        }
      }
    }
    .frame(height: Self.height * scale)
  }

  private func brand(_ color: WidgetBrandColor) -> Color {
    color.color(for: colorScheme)
  }
}

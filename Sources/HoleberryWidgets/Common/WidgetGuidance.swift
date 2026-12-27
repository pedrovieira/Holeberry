import SwiftUI

/// Centered logo with a guidance title and optional detail.
struct WidgetGuidanceView: View {
  let title: String
  let detail: String?
  let scale: CGFloat

  @Environment(\.colorScheme) private var colorScheme

  @ViewBuilder
  var body: some View {
    if let detail {
      guidance {
        VStack(spacing: 2 * scale) {
          Text(title)
            .font(.system(size: 10 * scale, weight: .semibold))
            .foregroundStyle(brand(.primaryText))
          Text(detail)
            .font(.system(size: 9 * scale, weight: .medium))
            .foregroundStyle(brand(.secondaryText))
        }
      }
    } else {
      guidance {
        Text(title)
          .font(.system(size: 10 * scale, weight: .medium))
          .foregroundStyle(brand(.secondaryText))
      }
    }
  }

  private func guidance<Content: View>(
    @ViewBuilder content: () -> Content
  ) -> some View {
    VStack(spacing: 12 * scale) {
      Image("holeberry-logo")
        .resizable()
        .scaledToFit()
        .frame(width: 40 * scale, height: 40 * scale)
        .accessibilityHidden(true)
      content()
        .multilineTextAlignment(.center)
        .fixedSize(horizontal: false, vertical: true)
    }
    .padding(.horizontal, 17 * scale)
    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .center)
  }

  private func brand(_ color: WidgetBrandColor) -> Color {
    color.color(for: colorScheme)
  }
}

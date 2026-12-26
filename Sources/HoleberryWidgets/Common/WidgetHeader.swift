import HoleberryCore
import SwiftUI

/// Header row with the scope's status dot, optional status text, and optional trailing text.
struct WidgetHeader: View {
  let status: WidgetScopeStatus
  let trailingText: String?
  let trailingWeight: Font.Weight
  let scale: CGFloat

  @Environment(\.colorScheme) private var colorScheme

  var body: some View {
    HStack(alignment: .center, spacing: 4 * scale) {
      Circle()
        .fill(healthColor)
        .frame(width: 10 * scale, height: 10 * scale)
      if status.isScopedToServer || status.availability != .noneAvailable {
        Text(status.statusText)
          .font(.system(size: 9 * scale, weight: .semibold))
          .foregroundStyle(brand(.primaryText))
          .lineLimit(1)
          .minimumScaleFactor(0.75)
      }
      Spacer(minLength: 4 * scale)
      if let trailingText {
        Text(verbatim: trailingText)
          .font(.system(size: 9 * scale, weight: trailingWeight))
          .foregroundStyle(brand(.secondaryText))
          .lineLimit(1)
          .fixedSize()
      }
    }
    .frame(height: 12 * scale)
  }

  private var healthColor: Color {
    switch status.availability {
    case .allAvailable: return ServerStatusColor.healthy.color
    case .someAvailable: return ServerStatusColor.partial.color
    case .noneAvailable: return ServerStatusColor.offline.color
    case .notChecked: return ServerStatusColor.inactive.color
    }
  }

  private func brand(_ color: WidgetBrandColor) -> Color {
    color.color(for: colorScheme)
  }
}

import HoleberryCore
import SwiftUI

private enum LargeLayout {
  static let headerGap: CGFloat = 10
  static let captionGap: CGFloat = 8
  static let stripGap: CGFloat = 6
  static let legendGap: CGFloat = 9
  static let dividerHeight: CGFloat = 0.5
  static let rowsGap: CGFloat = 9
  static let legendHeight: CGFloat = 12
  static let rankWidth: CGFloat = 17
  static let capacity = 10
}

extension TopBlockedDomainsEntryView {
  func largeContent(scale: CGFloat) -> some View {
    VStack(alignment: .leading, spacing: 0) {
      header(scale: scale)
      captionLine(scale: scale)
        .padding(.top, LargeLayout.headerGap * scale)
      shareStrip(scale: scale)
        .padding(.top, LargeLayout.captionGap * scale)
      legendLine(scale: scale)
        .padding(.top, LargeLayout.stripGap * scale)
      divider(scale: scale)
        .padding(.top, LargeLayout.legendGap * scale)
      rows(scale: scale)
        .padding(.top, LargeLayout.rowsGap * scale)
    }
  }

  private func shareStrip(scale: CGFloat) -> some View {
    BlockedShareStrip(
      topSharePercent: entry.topBlocked?.topSharePercent ?? 0,
      showsOther: entry.otherSharePercent != nil,
      scale: scale
    )
  }

  private func legendLine(scale: CGFloat) -> some View {
    HStack(alignment: .center, spacing: 0) {
      legendGroup(
        percent: entry.topBlocked?.topSharePercent ?? 0,
        suffix: " \(entry.topShareLabel)",
        valueColor: brand(.blocked),
        markerColor: brand(.blocked),
        scale: scale
      )
      Spacer(minLength: 12 * scale)
      if let otherSharePercent = entry.otherSharePercent {
        legendGroup(
          percent: otherSharePercent,
          suffix: " all other domains",
          valueColor: brand(.primaryText),
          markerColor: brand(.totalBar),
          scale: scale
        )
      }
    }
    .frame(height: LargeLayout.legendHeight * scale)
  }

  private func legendGroup(
    percent: Int,
    suffix: String,
    valueColor: Color,
    markerColor: Color,
    scale: CGFloat
  ) -> some View {
    HStack(alignment: .lastTextBaseline, spacing: 4 * scale) {
      Rectangle()
        .fill(markerColor)
        .frame(width: 6 * scale, height: 6 * scale)
        .alignmentGuide(.lastTextBaseline) { dimensions in
          dimensions[.bottom]
        }
      HStack(alignment: .lastTextBaseline, spacing: 0) {
        Text(verbatim: "\(percent)%")
          .font(.system(size: 11 * scale, weight: .semibold))
          .foregroundStyle(valueColor)
        Text(verbatim: suffix)
          .font(.system(size: 10 * scale, weight: .regular))
          .foregroundStyle(brand(.secondaryText))
      }
    }
    .lineLimit(1)
    .fixedSize()
  }

  private func divider(scale: CGFloat) -> some View {
    Rectangle()
      .fill(brand(.divider))
      .frame(maxWidth: .infinity)
      .frame(height: LargeLayout.dividerHeight * scale)
  }

  private func rows(scale: CGFloat) -> some View {
    GeometryReader { proxy in
      let areaHeight = proxy.size.height / scale
      let pitch = TopBlockedDomainsLayout.rowPitch(areaHeight: areaHeight, capacity: LargeLayout.capacity) * scale
      let domains = entry.domains(for: .systemLarge)
      let peak = domains.map(\.count).max() ?? 0
      ZStack(alignment: .topLeading) {
        ForEach(Array(domains.enumerated()), id: \.offset) { index, domain in
          TopBlockedDomainRow(
            rank: index + 1,
            domain: domain,
            peak: peak,
            rankWidth: LargeLayout.rankWidth,
            scale: scale
          )
          .offset(y: CGFloat(index) * pitch)
        }
      }
      .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }
  }
}

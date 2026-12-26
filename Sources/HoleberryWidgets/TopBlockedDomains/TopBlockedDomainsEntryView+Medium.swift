import HoleberryCore
import SwiftUI

private enum MediumLayout {
  static let headerGap: CGFloat = 10
  static let captionGap: CGFloat = 7
  static let rankWidth: CGFloat = 12
  static let capacity = 5
}

extension TopBlockedDomainsEntryView {
  func mediumContent(scale: CGFloat) -> some View {
    VStack(alignment: .leading, spacing: 0) {
      header(scale: scale)
      captionLine(scale: scale)
        .padding(.top, MediumLayout.headerGap * scale)
      rows(scale: scale)
        .padding(.top, MediumLayout.captionGap * scale)
    }
  }

  private func rows(scale: CGFloat) -> some View {
    GeometryReader { proxy in
      let areaHeight = proxy.size.height / scale
      let pitch = TopBlockedDomainsLayout.rowPitch(areaHeight: areaHeight, capacity: MediumLayout.capacity) * scale
      let domains = entry.domains(for: .systemMedium)
      let peak = domains.map(\.count).max() ?? 0
      ZStack(alignment: .topLeading) {
        ForEach(Array(domains.enumerated()), id: \.offset) { index, domain in
          TopBlockedDomainRow(
            rank: index + 1,
            domain: domain,
            peak: peak,
            rankWidth: MediumLayout.rankWidth,
            scale: scale
          )
          .offset(y: CGFloat(index) * pitch)
        }
      }
      .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }
  }
}

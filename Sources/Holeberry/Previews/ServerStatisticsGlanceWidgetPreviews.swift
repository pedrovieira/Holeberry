import Foundation
import HoleberryCore
import SwiftUI
import WidgetKit

// Xcode cannot host previews in a macOS widget extension: it launches the
// `widgetExtension` process type, which macOS does not support
// ("No plugin is registered to launch the process type widgetExtension").
// Keep the view compiled into the app target and preview it here instead.
// Previews use the macOS systemSmall, systemMedium, and systemLarge widget
// sizes via `WidgetPreviewSize`.
#Preview("Small · All states") {
  WidgetPreviewGrid(family: .systemSmall)
}

#Preview("Medium · All states") {
  WidgetPreviewGrid(family: .systemMedium)
}

#Preview("Large · All states") {
  WidgetPreviewGrid(family: .systemLarge)
}

private func previewSize(for family: WidgetFamily) -> WidgetPreviewSize {
  switch family {
  case .systemMedium: return .systemMedium
  case .systemLarge: return .systemLarge
  default: return .systemSmall
  }
}

private struct WidgetPreviewTile: Identifiable, Sendable {
  let title: String
  let entry: @Sendable (WidgetFamily) -> QueryStatisticsEntry
  let colorScheme: ColorScheme?
  let wideOnly: Bool
  let largeOnly: Bool

  var id: String { title }

  init(
    _ title: String,
    colorScheme: ColorScheme? = nil,
    wideOnly: Bool = false,
    largeOnly: Bool = false,
    entry: @escaping @Sendable (WidgetFamily) -> QueryStatisticsEntry
  ) {
    self.title = title
    self.entry = entry
    self.colorScheme = colorScheme
    self.wideOnly = wideOnly
    self.largeOnly = largeOnly
  }

  static let all: [WidgetPreviewTile] = [
    WidgetPreviewTile("Healthy · Light", colorScheme: .light) { .placeholder(family: $0) },
    WidgetPreviewTile("Healthy · Dark", colorScheme: .dark) { .placeholder(family: $0) },
    WidgetPreviewTile("Uneven load", largeOnly: true) { WidgetPreviewData.unevenLoad(family: $0) },
    WidgetPreviewTile("Chart unavailable", wideOnly: true) { _ in WidgetPreviewData.chartUnavailable() },
    WidgetPreviewTile("First half empty", wideOnly: true) { WidgetPreviewData.firstHalfEmpty(family: $0) },
    WidgetPreviewTile("Partial") { WidgetPreviewData.partial(family: $0) },
    WidgetPreviewTile("All offline") { _ in WidgetPreviewData.allOffline() },
    WidgetPreviewTile("No servers") { _ in WidgetPreviewData.noServers() },
    WidgetPreviewTile("Setup required") { _ in .setupRequired() },
    WidgetPreviewTile("Edit widget") { _ in WidgetPreviewData.editWidget() },
    WidgetPreviewTile("Zero") { WidgetPreviewData.zero(family: $0) },
    WidgetPreviewTile("Large numbers") { WidgetPreviewData.largeNumbers(family: $0) },
    WidgetPreviewTile("Stale") { WidgetPreviewData.stale(family: $0) },
    WidgetPreviewTile("Long server names", largeOnly: true) { WidgetPreviewData.longServerNames(family: $0) },
    WidgetPreviewTile("One saved server", largeOnly: true) { WidgetPreviewData.oneSavedServer(family: $0) },
    WidgetPreviewTile("One server") { WidgetPreviewData.individual(family: $0) },
    WidgetPreviewTile("One server · Long name") { WidgetPreviewData.individualLongName(family: $0) },
    WidgetPreviewTile("One server · Unavailable") { _ in WidgetPreviewData.individualUnavailable() },
    WidgetPreviewTile("One server · Server removed") { _ in WidgetPreviewData.removedServer() }
  ]
}

private struct WidgetPreviewGrid: View {
  let family: WidgetFamily

  private static let spacing: CGFloat = 24
  private static let padding: CGFloat = 24

  private var size: WidgetPreviewSize {
    previewSize(for: family)
  }

  private var columns: [GridItem] {
    let count = family == .systemMedium ? 3 : 4
    return Array(repeating: GridItem(.fixed(size.width), spacing: Self.spacing), count: count)
  }

  private var tiles: [WidgetPreviewTile] {
    WidgetPreviewTile.all.filter { tile in
      if tile.largeOnly { return family == .systemLarge }
      if tile.wideOnly { return family != .systemSmall }
      return true
    }
  }

  var body: some View {
    LazyVGrid(columns: columns, alignment: .leading, spacing: Self.spacing) {
      ForEach(tiles) { tile in
        WidgetPreviewTileView(tile: tile, family: family)
      }
    }
    .padding(Self.padding)
  }
}

private struct WidgetPreviewTileView: View {
  let tile: WidgetPreviewTile
  let family: WidgetFamily

  @Environment(\.colorScheme) private var colorScheme

  var body: some View {
    VStack(alignment: .leading, spacing: 6) {
      Text(tile.title)
        .font(.caption)
        .foregroundStyle(.secondary)
      WidgetPreviewTileSurface(tile: tile, family: family)
        .environment(\.colorScheme, tile.colorScheme ?? colorScheme)
    }
  }
}

private struct WidgetPreviewTileSurface: View {
  let tile: WidgetPreviewTile
  let family: WidgetFamily

  @Environment(\.colorScheme) private var colorScheme

  private var size: WidgetPreviewSize {
    previewSize(for: family)
  }

  var body: some View {
    ServerStatisticsGlanceWidgetEntryView(entry: tile.entry(family), family: family)
      .widgetPreviewFrame(size)
      .background(WidgetBrandColor.tileGradient(for: colorScheme))
      .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
  }
}

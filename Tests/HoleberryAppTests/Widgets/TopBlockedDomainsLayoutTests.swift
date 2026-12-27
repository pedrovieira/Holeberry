import AppKit
import Foundation
import HoleberryCore
import SwiftUI
import Testing
import WidgetKit

@Suite("TopBlockedDomainsLayout")
@MainActor
struct TopBlockedDomainsLayoutTests {
  private static let renderScale: CGFloat = 4

  @Test func rowPitch() {
    #expect(TopBlockedDomainsLayout.rowPitch(areaHeight: 87, capacity: 5) == 18.25)
    #expect(abs(TopBlockedDomainsLayout.rowPitch(areaHeight: 227, capacity: 10) - 23.667) <= 0.001)
  }

  @Test func barWidth() {
    #expect(TopBlockedDomainsLayout.barWidth(count: 10, peak: 10, available: 80, minimum: 1) == 80)
    #expect(TopBlockedDomainsLayout.barWidth(count: 5, peak: 10, available: 80, minimum: 1) == 40)
    #expect(TopBlockedDomainsLayout.barWidth(count: 1, peak: 1_000_000, available: 80, minimum: 1) == 1)
    #expect(TopBlockedDomainsLayout.barWidth(count: 1, peak: 0, available: 80, minimum: 1) == 1)
  }

  @Test(arguments: [WidgetFamily.systemMedium, WidgetFamily.systemLarge])
  func fullListHasEqualEdges(family: WidgetFamily) throws {
    let size = family == .systemMedium ? WidgetPreviewSize.systemMedium : WidgetPreviewSize.systemLarge
    let scale = family == .systemMedium ? size.height / 160 : size.width / 342.5
    let now = Date(timeIntervalSince1970: 2_000)
    let entry = TopBlockedDomainsEntry.placeholder(now: now, scope: .all, serverName: nil)
    let view = TopBlockedDomainsEntryView(entry: entry, family: family)
      .widgetPreviewFrame(size)
      .background(Color.white)
      .environment(\.colorScheme, .light)
    let renderer = ImageRenderer(content: view)
    renderer.scale = Self.renderScale
    let image = try #require(renderer.cgImage)
    let pixels = try PixelBuffer(image: image)
    let dotColumns = Int(ceil(17 * scale * Self.renderScale))...Int(floor(27 * scale * Self.renderScale))
    let countColumns = Int(ceil(291.5 * scale * Self.renderScale))...Int(floor(325.5 * scale * Self.renderScale))
    let topRow = try #require(pixels.firstContentRow(columns: dotColumns))
    let bottomRow = try #require(pixels.lastContentRow(columns: countColumns))
    let topSpace = Double(topRow) / Double(Self.renderScale * scale)
    let bottomSpace = Double(pixels.height - 1 - bottomRow) / Double(Self.renderScale * scale)
    #expect(abs(topSpace - bottomSpace) <= 0.5)
  }

  @Test(arguments: [999_900, 12_300_000])
  func wideCountsAreNotCut(count: Int) {
    let format = TopBlockedDomainsLayout.countFormat.locale(Locale(identifier: "en_US"))
    let text = count.formatted(format)
    let expected = [999_900: "999.9K", 12_300_000: "12.3M"][count]
    #expect(text == expected)
    let font = NSFont.monospacedDigitSystemFont(
      ofSize: TopBlockedDomainsLayout.countFontSize,
      weight: .medium
    )
    let width = (text as NSString).size(withAttributes: [.font: font]).width
    let scaledWidth = width * TopBlockedDomainsLayout.countMinimumScaleFactor
    #expect(scaledWidth <= TopBlockedDomainsLayout.countWidth)
  }
}

private enum PixelBufferError: Error {
  case context
}

private struct PixelBuffer {
  let width: Int
  let height: Int
  let bytes: [UInt8]

  private static let threshold = 30

  init(image: CGImage) throws {
    let pixelWidth = image.width
    let pixelHeight = image.height
    var buffer = [UInt8](repeating: 0, count: pixelWidth * pixelHeight * 4)
    let colorSpace = CGColorSpaceCreateDeviceRGB()
    let drawn = buffer.withUnsafeMutableBytes { raw -> Bool in
      guard
        let context = CGContext(
          data: raw.baseAddress,
          width: pixelWidth,
          height: pixelHeight,
          bitsPerComponent: 8,
          bytesPerRow: pixelWidth * 4,
          space: colorSpace,
          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        )
      else { return false }
      context.draw(image, in: CGRect(x: 0, y: 0, width: pixelWidth, height: pixelHeight))
      return true
    }
    guard drawn else { throw PixelBufferError.context }
    width = pixelWidth
    height = pixelHeight
    bytes = buffer
  }

  func firstContentRow(columns: ClosedRange<Int>) -> Int? {
    for row in 0..<height {
      for column in columns where differsFromBackground(column: column, row: row) {
        return row
      }
    }
    return nil
  }

  func lastContentRow(columns: ClosedRange<Int>) -> Int? {
    for row in stride(from: height - 1, through: 0, by: -1) {
      for column in columns where differsFromBackground(column: column, row: row) {
        return row
      }
    }
    return nil
  }

  private func differsFromBackground(column: Int, row: Int) -> Bool {
    let background = pixel(column: 1, row: row)
    let current = pixel(column: column, row: row)
    let difference = max(
      abs(current.red - background.red),
      max(abs(current.green - background.green), abs(current.blue - background.blue))
    )
    return difference > Self.threshold
  }

  private func pixel(column: Int, row: Int) -> PixelColor {
    let offset = (row * width + column) * 4
    return PixelColor(
      red: Int(bytes[offset]),
      green: Int(bytes[offset + 1]),
      blue: Int(bytes[offset + 2])
    )
  }
}

private struct PixelColor {
  let red: Int
  let green: Int
  let blue: Int
}

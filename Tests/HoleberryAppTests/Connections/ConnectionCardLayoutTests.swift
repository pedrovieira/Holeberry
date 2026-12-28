import AppKit
import HoleberryCore
import SwiftUI
import Testing

@MainActor
@Suite("Connection card layout")
struct ConnectionCardLayoutTests {
  /// 380 pt Settings card minus its two 10 pt insets.
  private static let rowWidth: CGFloat = 360

  @Test("every row fits the settings width")
  func everyRowFitsTheSettingsWidth() {
    for state in ConnectionCardPreviewState.allCases {
      let row = ConnectionCardView(
        config: state.config,
        state: state.state,
        isChecking: state.isChecking,
        onEdit: {},
        onDelete: {},
        onReauthenticate: {},
        onCertificateAction: {},
        onRetry: { state.state ?? .healthy },
        initialRetryFailed: state.retryFailed
      )
      .fixedSize()
      let hostingView = NSHostingView(rootView: row)
      hostingView.layoutSubtreeIfNeeded()
      let width = hostingView.fittingSize.width
      #expect(width <= Self.rowWidth, "\(state.rawValue): \(String(format: "%.1f", width)) pt")
    }
  }

  @Test("long text never shrinks the fix button")
  func longTextNeverShrinksTheFixButton() throws {
    let home = try renderRow(label: "Home")
    let long = try renderRow(label: String(repeating: "Long name ", count: 8))
    let trailingWidth = signInButtonWidth() + 6 + 22
    let homeStrip = try home.trailingStrip(width: trailingWidth)
    let longStrip = try long.trailingStrip(width: trailingWidth)

    #expect(homeStrip.hasContent, "Home strip is blank")
    #expect(longStrip.hasContent, "Long name strip is blank")
    let difference = homeStrip.firstDifference(from: longStrip)
    #expect(difference == nil, "trailing strip differs at byte \(difference ?? -1)")
  }

  private func renderRow(label: String) throws -> RenderedRow {
    let config = ServerConfig(
      label: label,
      icon: "house.fill",
      url: "http://pi.hole",
      kind: .pihole(.v6)
    )
    let row = ConnectionCardView(
      config: config,
      state: .authError(reason: .authenticationFailed),
      isChecking: false,
      onEdit: {},
      onDelete: {},
      onReauthenticate: {},
      onCertificateAction: {},
      onRetry: { .healthy }
    )
    .frame(width: Self.rowWidth, alignment: .leading)
    .background(Color(nsColor: .windowBackgroundColor))
    let hostingView = NSHostingView(rootView: row)
    hostingView.layoutSubtreeIfNeeded()
    let size = NSSize(width: Self.rowWidth, height: hostingView.fittingSize.height)
    let window = NSWindow(
      contentRect: NSRect(origin: .zero, size: size),
      styleMask: [.borderless],
      backing: .buffered,
      defer: false
    )
    window.isReleasedWhenClosed = false
    window.isOpaque = true
    window.backgroundColor = .windowBackgroundColor
    window.appearance = NSAppearance(named: .aqua)
    window.contentView = hostingView
    window.setContentSize(size)
    window.orderFront(nil)
    defer { window.close() }

    hostingView.layoutSubtreeIfNeeded()
    hostingView.displayIfNeeded()
    let bounds = hostingView.bounds
    guard let bitmap = hostingView.bitmapImageRepForCachingDisplay(in: bounds) else {
      throw RowRenderError.missingBitmap
    }
    hostingView.cacheDisplay(in: bounds, to: bitmap)
    return try RenderedRow(bitmap: bitmap)
  }

  private func signInButtonWidth() -> CGFloat {
    let button = Button(
      action: {},
      label: {
        Text("Sign In…")
          .font(.system(size: 12, weight: .medium))
      }
    )
    .buttonStyle(.bordered)
    .controlSize(.small)
    let hostingView = NSHostingView(rootView: button)
    hostingView.layoutSubtreeIfNeeded()
    return hostingView.fittingSize.width
  }

  @Test("auth failure short subtitles")
  func authFailureShortSubtitles() {
    #expect(AuthFailureReason.missingCredential.shortSubtitleText == "No saved password or token")
    #expect(
      AuthFailureReason.passwordMayHaveChanged.shortSubtitleText == "Password may have changed"
    )
    #expect(AuthFailureReason.authenticationFailed.shortSubtitleText == "Couldn't sign in")
    #expect(AuthFailureReason.totpRequired.shortSubtitleText == "Use an app password")
    #expect(AuthFailureReason.rateLimited.shortSubtitleText == "Too many attempts. Try later")
    #expect(AuthFailureReason.sessionLimitReached.shortSubtitleText == "Session limit reached")
  }

  @Test("certificate short subtitles")
  func certificateShortSubtitles() {
    #expect(CertificateIssue.certificateChanged.shortCardSubtitle == "Certificate changed")
    #expect(CertificateIssue.certificateUntrusted.shortCardSubtitle == "Certificate not trusted")
    #expect(CertificateIssue.insecureRedirect.shortCardSubtitle == "Certificate not trusted")
  }

  @Test("certificate short action titles")
  func certificateShortActionTitles() {
    #expect(CertificateIssue.certificateChanged.shortCardActionTitle == "Trust…")
    #expect(CertificateIssue.certificateUntrusted.shortCardActionTitle == "Trust…")
    #expect(CertificateIssue.insecureRedirect.shortCardActionTitle == "Use HTTPS…")
  }

  @Test("only shortened hints have a tooltip")
  func onlyShortenedHintsHaveATooltip() {
    #expect(ConnectionCardView.hintTooltip(full: "A", short: "A") == nil)
    #expect(ConnectionCardView.hintTooltip(full: "A long", short: "A") == "A long")
  }
}

private struct RenderedRow {
  let pixelWidth: Int
  let pixelHeight: Int
  let scale: CGFloat
  let bytesPerRow: Int
  let samplesPerPixel: Int
  let background: [UInt8]
  let bytes: [UInt8]

  init(bitmap: NSBitmapImageRep) throws {
    guard
      let bitmapData = bitmap.bitmapData,
      !bitmap.isPlanar,
      bitmap.bitsPerSample == 8,
      bitmap.size.width > 0
    else {
      throw RowRenderError.unsupportedBitmap
    }
    pixelWidth = bitmap.pixelsWide
    pixelHeight = bitmap.pixelsHigh
    scale = CGFloat(bitmap.pixelsWide) / bitmap.size.width
    bytesPerRow = bitmap.bytesPerRow
    samplesPerPixel = bitmap.samplesPerPixel
    let copiedBytes = Array(
      UnsafeBufferPointer(start: bitmapData, count: bytesPerRow * pixelHeight)
    )
    bytes = copiedBytes
    background = Array(copiedBytes[0..<samplesPerPixel])
  }

  func trailingStrip(width: CGFloat) throws -> TrailingStrip {
    let columns = Int((width * scale).rounded(.up))
    guard columns > 0, columns <= pixelWidth else {
      throw RowRenderError.invalidStripWidth
    }
    let startColumn = pixelWidth - columns
    let stripRowBytes = columns * samplesPerPixel
    var pixels: [UInt8] = []
    pixels.reserveCapacity(stripRowBytes * pixelHeight)
    for row in 0..<pixelHeight {
      let start = row * bytesPerRow + startColumn * samplesPerPixel
      pixels.append(contentsOf: bytes[start..<(start + stripRowBytes)])
    }
    return TrailingStrip(pixels: pixels, hasContent: containsContent(in: pixels, columns: columns))
  }

  private func containsContent(in pixels: [UInt8], columns: Int) -> Bool {
    for pixel in 0..<(columns * pixelHeight) {
      let offset = pixel * samplesPerPixel
      for sample in 0..<samplesPerPixel
      where abs(Int(pixels[offset + sample]) - Int(background[sample])) > 8 {
        return true
      }
    }
    return false
  }
}

private struct TrailingStrip {
  let pixels: [UInt8]
  let hasContent: Bool

  func firstDifference(from other: TrailingStrip) -> Int? {
    guard pixels.count == other.pixels.count else {
      return min(pixels.count, other.pixels.count)
    }
    return pixels.indices.first { pixels[$0] != other.pixels[$0] }
  }
}

private enum RowRenderError: Error {
  case missingBitmap
  case unsupportedBitmap
  case invalidStripWidth
}

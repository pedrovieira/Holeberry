import SwiftUI

/// The "Browser Tab" section of the General settings tab: the unblocking
/// toggle, its info popover, and the explanatory sublabel.
struct BrowserTabSettingsView: View {
  @Binding var isEnabled: Bool
  @Binding var checkQueryHistoryBeforeUnblock: Bool

  @State private var showingBrowserInfo = false

  /// The sentence about which permission browser tab unblocking may require.
  /// The Files & Folders (app-data) part only exists on macOS 27 and later,
  /// so older systems keep the original wording.
  private var permissionRequirementText: String {
    var prefixText = "May require Automation"

    if #available(macOS 27.0, *) {
      prefixText += " or \"Files and Folders\""
    }

    return prefixText + " permission to read the current browser tab."
  }

  var body: some View {
    Section("Browser Tab") {
      VStack(alignment: .leading) {
        HStack(spacing: 6) {
          BetaBadge()

          Text("Enable browser tab unblocking")

          Button {
            showingBrowserInfo.toggle()
          } label: {
            Image(systemName: "info.circle")
              .font(.system(size: 11))
              .foregroundColor(.secondary)
          }
          .buttonStyle(.plain)
          .popover(isPresented: $showingBrowserInfo) {
            BrowserTabInfoPopover {
              showingBrowserInfo = false
            }
          }

          Spacer()

          Toggle("", isOn: $isEnabled)
            .labelsHidden()
            .accessibilityLabel("Enable browser tab unblocking")
        }

        Text("Quickly unblock a URL from your browser. " + permissionRequirementText)
          .font(.callout)
          .foregroundColor(.secondary)
          .fixedSize(horizontal: false, vertical: true)
      }

      VStack(alignment: .leading) {
        HStack(spacing: 6) {
          Text("Warn when Pi-hole isn't blocking the site")
            .foregroundStyle(isEnabled ? .primary : .tertiary)

          Spacer()

          Toggle("", isOn: $checkQueryHistoryBeforeUnblock)
            .labelsHidden()
            .accessibilityLabel("Warn when Pi-hole isn't blocking the site")
        }

        Text(
          "Before unblocking a browser tab, Holeberry checks the last 15 minutes of queries "
            + "from this Mac. If Pi-hole allowed the site, you'll see a warning instead."
        )
        .font(.callout)
        .foregroundStyle(isEnabled ? .secondary : .tertiary)
        .fixedSize(horizontal: false, vertical: true)
      }
      .disabled(!isEnabled)
    }
  }
}

/// Popover with details about browser tab unblocking: the supported engines,
/// the experimental Firefox/Zen support, and a link to the full browser list.
private struct BrowserTabInfoPopover: View {
  /// Called when the user opens the full browser list so the popover can close.
  let onOpenFullList: () -> Void

  /// URL of the full supported-browsers list on the tag matching this app's
  /// bundle version (e.g. `v1.0.2`), so users see a list matching the version
  /// they're running. Falls back to `main` if the version is unavailable.
  private var supportedBrowsersURL: URL? {
    let ref = Bundle.main.releaseVersionNumber.map { "v\($0)" } ?? "main"
    return URL(
      string: "https://github.com/pedrovieira/Holeberry/blob/\(ref)/docs/SUPPORTED-BROWSERS.md"
    )
  }

  var body: some View {
    VStack(alignment: .leading, spacing: 8) {
      Text("Browser Tab Unblocking")
        .font(.system(size: 12, weight: .semibold))

      Text("Holeberry can unblock the domain from your current browser tab. It supports:")
        .font(.system(size: 11))
        .foregroundColor(.secondary)
        .fixedSize(horizontal: false, vertical: true)

      VStack(alignment: .leading, spacing: 2) {
        Text("• WebKit (Safari, Orion)")
        Text("• Chromium (Chrome, etc.)")
        Text("• Gecko (Firefox, Zen, etc.)")
      }
      .font(.system(size: 11))

      Text("Support for Gecko-based browsers is experimental and not fully tested.")
        .font(.system(size: 11))
        .foregroundColor(.secondary)
        .fixedSize(horizontal: false, vertical: true)

      Button {
        onOpenFullList()
        if let url = supportedBrowsersURL {
          NSWorkspace.shared.open(url)
        }
      } label: {
        HStack(spacing: 3) {
          Text("Full list of supported browsers")
          Image(systemName: "arrow.up.right")
            .font(.system(size: 9))
        }
      }
      .buttonStyle(.plain)
      .font(.system(size: 11))
      .foregroundColor(.accentColor)
    }
    .padding(12)
    .frame(width: 260)
  }
}

/// A small gold "Beta" pill with a gold-brown border, marking the browser tab
/// unblocking feature as experimental: it is not fully tested across all
/// supported browsers.
private struct BetaBadge: View {
  private static let gold = Color(red: 0.85, green: 0.65, blue: 0.13)
  private static let goldBrown = Color(red: 0.60, green: 0.44, blue: 0.06)

  var body: some View {
    Text("Beta")
      .font(.system(size: 10, weight: .semibold))
      .foregroundColor(.black)
      .padding(.horizontal, 6)
      .padding(.vertical, 2)
      .background(
        Capsule()
          .fill(Self.gold)
          .overlay(Capsule().strokeBorder(Self.goldBrown, lineWidth: 1))
      )
      .help("Not fully tested for all browsers")
  }
}

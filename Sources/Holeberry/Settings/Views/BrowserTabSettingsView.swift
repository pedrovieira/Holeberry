import SwiftUI

/// The "Browser Tab" section of the General settings tab: the unblocking
/// toggle, its info popover, and the explanatory sublabel.
struct BrowserTabSettingsView: View {
  @Binding var isEnabled: Bool
  @Binding var checkQueryHistoryBeforeUnblock: Bool

  @State private var showingBrowserInfo = false

  var body: some View {
    Section("Browser Tab") {
      VStack(alignment: .leading) {
        HStack(spacing: 6) {
          Text("Unblock sites from your browser tab")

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
            .accessibilityLabel("Unblock sites from your browser tab")
        }

        Text("Adds the current site to the menu. macOS may ask for permission to read the tab.")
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

        Text("Checks this Mac's last 15 minutes of queries before unblocking.")
          .font(.callout)
          .foregroundStyle(isEnabled ? .secondary : .tertiary)
          .fixedSize(horizontal: false, vertical: true)
      }
      .disabled(!isEnabled)
    }
  }
}

/// Popover with details about browser tab unblocking: supported browsers and
/// a link to the full browser list.
private struct BrowserTabInfoPopover: View {
  /// Called when the user opens the full browser list so the popover can close.
  let onOpenFullList: () -> Void

  /// URL of the full supported-browsers list matching this app's bundle
  /// version, so users see a list matching the version they're running.
  private var supportedBrowsersURL: URL? {
    SettingsLinks.supportedBrowsersURL(releaseVersion: Bundle.main.releaseVersionNumber)
  }

  var body: some View {
    VStack(alignment: .leading, spacing: 8) {
      Text("Browser Tab Unblocking")
        .font(.system(size: 12, weight: .semibold))

      Text(
        "Works with Safari, Chrome, Firefox, and many related browsers. "
          + "Support for Firefox-based browsers is experimental."
      )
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

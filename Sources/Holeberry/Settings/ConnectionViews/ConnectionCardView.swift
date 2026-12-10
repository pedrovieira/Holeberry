import HoleberryCore
import SwiftUI

struct ConnectionCardView: View {
  let config: ServerConfig
  let state: ServerConnectionState?
  let isChecking: Bool
  let onEdit: () -> Void
  let onDelete: () -> Void
  let onReauthenticate: () -> Void
  let onCertificateAction: () -> Void
  let onRetry: () async -> ServerConnectionState

  @State private var manualRetryFailed = false

  private var model: ConnectionCardModel {
    ConnectionCardModel(config: config, state: state)
  }

  var body: some View {
    HStack(alignment: .center, spacing: 8) {
      PulsingStatusDot(color: model.dotColor.color, isActive: model.isPulsing)
        .frame(width: 6, height: 6)

      if let icon = config.icon {
        Image(systemName: icon)
          .font(.system(size: 12))
          .foregroundColor(.secondary)
      }

      VStack(alignment: .leading, spacing: 2) {
        Text(model.displayName)
          .font(.system(size: 12, weight: .semibold))
          .lineLimit(1)
          .truncationMode(.tail)
        subtitleView
      }
      .layoutPriority(1)

      Spacer()

      HStack(spacing: 6) {
        if model.isErrorState {
          fixButton
        } else {
          Text(model.versionLabel)
            .font(.system(size: 9, weight: .medium))
            .foregroundColor(.secondary)
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .background(Color(nsColor: .quaternaryLabelColor))
            .clipShape(Capsule())
        }

        RedMenuButton(
          config: config,
          editAction: onEdit,
          deleteAction: onDelete,
          reauthenticateAction: onReauthenticate,
          certificateAction: onCertificateAction,
          retryAction: { Task { _ = await onRetry() } },
          state: state
        )
        .frame(width: 22, height: 22)
        .fixedSize()
      }
    }
    .padding(.vertical, 4)
    .frame(maxWidth: .infinity, alignment: .leading)
    .contentShape(Rectangle())
    .onChange(of: state) { _, _ in
      manualRetryFailed = false
    }
    .accessibilityElement(children: .combine)
    .accessibilityLabel(Self.accessibilityLabel(for: model, retryFailed: manualRetryFailed))
    .accessibilityAction {
      // The combined element announces the fix button; make it activatable.
      performFixAction()
    }
  }

  /// The action behind the fix button — shared by the button and the
  /// combined accessibility element.
  private func performFixAction() {
    switch model.fixAction(retryFailed: manualRetryFailed) {
    case .certificate:
      onCertificateAction()
    case .edit:
      onEdit()
    case .retry:
      Task {
        let result = await onRetry()
        if ConnectionCardModel.retryFailed(after: result) {
          manualRetryFailed = true
        }
      }
    case .reauthenticate:
      onReauthenticate()
    }
  }

  @ViewBuilder
  private var subtitleView: some View {
    switch model.subtitle {
    case .authFailure(let reason):
      subtitleRow(
        systemImage: "lock.fill",
        text: reason.subtitleText,
        color: .red.opacity(0.85),
        textOffset: 1
      )
    case .certificate(let issue):
      subtitleRow(
        systemImage: "lock.trianglebadge.exclamationmark",
        text: Self.certificateSubtitleText(issue),
        color: .red.opacity(0.85),
        textOffset: 1
      )
    case .unreachable(let lastSeen):
      subtitleRow(
        systemImage: "wifi.slash",
        text: Self.unreachableSubtitle(lastSeen: lastSeen),
        color: .secondary
      )
    case .link(let host):
      Button {
        if let url = URL(string: model.webUIURL) {
          NSWorkspace.shared.open(url)
        }
      } label: {
        HStack(spacing: 3) {
          Text(host)
            .font(.system(size: 10, design: .monospaced))
            .foregroundColor(.secondary)
          Image(systemName: "arrow.up.forward.square")
            .font(.system(size: 10))
            .foregroundColor(.secondary)
        }
      }
      .buttonStyle(PlainButtonStyle())
      .help("Open in browser")
    }
  }

  /// One subtitle row: status icon plus issue text, sharing the error styling.
  private func subtitleRow(
    systemImage: String,
    text: String,
    color: Color,
    textOffset: CGFloat = 0
  ) -> some View {
    HStack(spacing: 4) {
      Image(systemName: systemImage)
        .font(.system(size: 13))
        .foregroundColor(color)
      Text(text)
        .font(.system(size: 12))
        .foregroundColor(color)
        .lineLimit(2)
        .offset(y: textOffset)
    }
  }

  private var fixButton: some View {
    let title = Self.fixButtonTitle(for: model, retryFailed: manualRetryFailed)

    return Button(action: performFixAction) {
      Group {
        if isChecking {
          ProgressView()
            .controlSize(.small)
        } else {
          Text(title)
        }
      }
      .font(.system(size: 12, weight: .medium))
    }
    .buttonStyle(.bordered)
    .controlSize(.small)
    // The action label must never truncate or wrap — the button keeps its
    // full width; the title truncates and the issue text wraps instead.
    // Width is content-driven ("Retry" hugs, "Re-authenticate" is wider);
    // the spinner is narrower than every label, so the swap never reflows.
    .layoutPriority(2)
    .accessibilityLabel(Self.fixButtonAccessibilityLabel(title: title, name: model.displayName))
  }
}

// MARK: - Copy

extension ConnectionCardView {
  /// The fix button's title, after the model picks the action.
  static func fixButtonTitle(for model: ConnectionCardModel, retryFailed: Bool) -> String {
    switch model.fixAction(retryFailed: retryFailed) {
    case .certificate:
      return certificateIssue(for: model)?.cardActionTitle ?? String(localized: "Fix")
    case .retry:
      return String(localized: "Retry")
    case .edit:
      return String(localized: "Fix")
    case .reauthenticate:
      return String(localized: "Re-authenticate")
    }
  }

  /// The unreachable row's text. `now` keeps the relative age deterministic.
  static func unreachableSubtitle(
    lastSeen: Date?,
    now: Date = Date(),
    locale: Locale = .autoupdatingCurrent
  ) -> String {
    guard let lastSeen else {
      return String(localized: "Unreachable")
    }
    let relativeTime = RelativeAgeFormatter(style: .wholeMinutes, locale: locale)
      .string(since: lastSeen, relativeTo: now)
    return String(localized: "Unreachable · \(relativeTime)")
  }

  /// The certificate row's text, with the card's default for an unknown issue.
  static func certificateSubtitleText(_ issue: CertificateIssue?) -> String {
    issue?.cardSubtitle ?? String(localized: "Certificate not trusted")
  }

  /// The combined accessibility label for the whole card (rows 63-64).
  static func accessibilityLabel(for model: ConnectionCardModel, retryFailed: Bool) -> String {
    let name = model.displayName
    switch model.subtitle {
    case .authFailure(let reason):
      return "\(name), \(reason.subtitleText), button: Re-authenticate"
    case .certificate(let issue):
      let subtitle = certificateSubtitleText(issue)
      let action = issue?.cardActionTitle ?? String(localized: "Fix")
      return "\(name), \(subtitle), button: \(action)"
    case .unreachable:
      return "\(name), unreachable, button: \(retryFailed ? "Edit connection" : "Retry")"
    case .link:
      return name
    }
  }

  /// The fix button's accessibility label (row 65).
  static func fixButtonAccessibilityLabel(title: String, name: String) -> String {
    "\(title) \(name)"
  }

  private static func certificateIssue(for model: ConnectionCardModel) -> CertificateIssue? {
    if case .certificate(let issue) = model.subtitle {
      return issue
    }
    return nil
  }
}

struct PulsingStatusDot: View {
  let color: Color
  let isActive: Bool

  @State private var isPulsing = false

  var body: some View {
    ZStack {
      if isActive {
        Circle()
          .fill(color.opacity(0.35))
          .frame(width: 8, height: 8)
          .scaleEffect(isPulsing ? 2.5 : 1.0)
          .opacity(isPulsing ? 0.0 : 0.6)
      }

      Circle()
        .fill(color)
        .frame(width: 6, height: 6)
    }
    .onAppear { startPulse() }
    .onChange(of: isActive) { _, nowActive in
      if nowActive {
        startPulse()
      } else {
        isPulsing = false
      }
    }
  }

  private func startPulse() {
    guard isActive else { return }
    withAnimation(
      .easeOut(duration: 1.5)
        .repeatForever(autoreverses: false)
    ) {
      isPulsing = true
    }
  }
}

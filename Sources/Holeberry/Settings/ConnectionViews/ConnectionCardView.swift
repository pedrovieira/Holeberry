import HoleberryCore
import SwiftUI

// swiftlint:disable file_length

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

  private var model: Model {
    Model(config: config, state: state)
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
        if let title = Self.fixButtonTitle(for: model, retryFailed: manualRetryFailed) {
          fixButton(title: title)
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
    .modifier(
      FixAccessibilityAction(
        isAvailable: model.fixAction(retryFailed: manualRetryFailed) != nil,
        perform: performFixAction
      )
    )
  }

  /// The action behind the fix button — shared by the button and the
  /// combined accessibility element.
  private func performFixAction() {
    guard let action = model.fixAction(retryFailed: manualRetryFailed) else { return }
    switch action {
    case .certificate:
      onCertificateAction()
    case .edit:
      onEdit()
    case .retry:
      Task {
        let result = await onRetry()
        if Model.retryFailed(after: result) {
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

  private func fixButton(title: String) -> some View {
    Button(action: performFixAction) {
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
    // Width is content-driven ("Retry" hugs, "Sign In Again…" is wider);
    // the spinner is narrower than every label, so the swap never reflows.
    .layoutPriority(2)
    .accessibilityLabel(Self.fixButtonAccessibilityLabel(title: title, name: model.displayName))
  }
}

/// The card's default accessibility action, added only when the card has a fix.
///
/// The combined element announces the fix button; this makes it activatable.
/// A healthy or unknown card gets no action.
private struct FixAccessibilityAction: ViewModifier {
  let isAvailable: Bool
  let perform: () -> Void

  func body(content: Content) -> some View {
    if isAvailable {
      content.accessibilityAction { perform() }
    } else {
      content
    }
  }
}

// MARK: - Model

extension ConnectionCardView {
  /// What the card's fix control does.
  enum FixAction: Equatable, Sendable {
    case certificate
    case retry
    case edit
    case reauthenticate
  }

  /// The card's second line, before copy is applied.
  enum Subtitle: Equatable, Sendable {
    case authFailure(AuthFailureReason)
    case unreachable(Date?)
    /// `nil` when the URL cannot produce a `CertificateIssue`; the app falls
    /// back to its default certificate text.
    case certificate(CertificateIssue?)
    case link(host: String)
  }

  /// What the connection card shows for one server.
  ///
  /// Pure display logic: the saved config and the latest connection state go in,
  /// values come out. Copy stays in the app.
  struct Model: Sendable {
    let config: ServerConfig
    let state: ServerConnectionState?

    init(config: ServerConfig, state: ServerConnectionState?) {
      self.config = config
      self.state = state
    }

    /// The saved label, or the host when the label is nil or blank.
    ///
    /// Older builds could save a blank label.
    var displayName: String {
      config.displayName
    }

    /// The host of the saved URL; the raw URL when it has no parsable host.
    var hostname: String {
      URLComponents(string: config.url)?.host ?? config.url
    }

    var versionLabel: String {
      config.capabilities.kindLabel
    }

    var dotColor: ServerStatusColor {
      switch state {
      case .healthy: return .healthy
      case .authError, .certificateRejected: return .offline
      case .unreachable, nil: return .inactive
      }
    }

    /// Only a healthy server pulses.
    var isPulsing: Bool {
      state == .healthy
    }

    var isErrorState: Bool {
      switch state {
      case .authError, .unreachable, .certificateRejected: return true
      case .healthy, nil: return false
      }
    }

    /// The fix control's action, or `nil` when there is nothing to fix.
    ///
    /// A healthy or unknown server has no fix action.
    func fixAction(retryFailed: Bool) -> FixAction? {
      switch state {
      case .certificateRejected:
        if case .untrustedRedirect = CertificateIssue(config: config, state: state) {
          return .edit
        }
        return .certificate
      case .unreachable where retryFailed: return .edit
      case .unreachable: return .retry
      case .authError: return .reauthenticate
      case .healthy, nil: return nil
      }
    }

    var subtitle: Subtitle {
      switch state {
      case .authError(let reason):
        return .authFailure(reason)
      case .certificateRejected:
        return .certificate(CertificateIssue(config: config, state: state))
      case .unreachable(let lastSeen):
        return .unreachable(lastSeen)
      case .healthy, nil:
        return .link(host: hostname)
      }
    }

    /// The server's web UI URL.
    ///
    /// The saved URL is used verbatim, so a trailing slash gives a double slash
    /// (row 62).
    var webUIURL: String {
      config.url + config.capabilities.webPagePath
    }

    /// Whether a manual retry that returned `result` leaves the card in its
    /// failed-retry state (row 58).
    static func retryFailed(after result: ServerConnectionState?) -> Bool {
      result != .healthy
    }
  }
}

// MARK: - Copy

extension ConnectionCardView {
  /// The fix button's title, after the model picks the action.
  static func fixButtonTitle(for model: Model, retryFailed: Bool) -> String? {
    switch model.fixAction(retryFailed: retryFailed) {
    case nil:
      return nil
    case .certificate:
      return certificateIssue(for: model)?.cardActionTitle ?? String(localized: "Fix")
    case .retry:
      return String(localized: "Retry")
    case .edit:
      return String(localized: "Edit…")
    case .reauthenticate:
      return String(localized: "Sign In Again…")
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

  /// The combined accessibility label for the whole card.
  static func accessibilityLabel(for model: Model, retryFailed: Bool) -> String {
    let name = model.displayName
    switch model.subtitle {
    case .authFailure(let reason):
      return cardAccessibilityLabel(
        name: name,
        subtitle: reason.subtitleText,
        model: model,
        retryFailed: retryFailed
      )
    case .certificate(let issue):
      return cardAccessibilityLabel(
        name: name,
        subtitle: certificateSubtitleText(issue),
        model: model,
        retryFailed: retryFailed
      )
    case .unreachable:
      return cardAccessibilityLabel(
        name: name,
        subtitle: "unreachable",
        model: model,
        retryFailed: retryFailed
      )
    case .link:
      return name
    }
  }

  /// The fix button's accessibility label.
  static func fixButtonAccessibilityLabel(title: String, name: String) -> String {
    "\(title) \(name)"
  }

  private static func cardAccessibilityLabel(
    name: String,
    subtitle: String,
    model: Model,
    retryFailed: Bool
  ) -> String {
    guard let action = fixButtonTitle(for: model, retryFailed: retryFailed) else { return name }
    return "\(name), \(subtitle), button: \(action)"
  }

  private static func certificateIssue(for model: Model) -> CertificateIssue? {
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

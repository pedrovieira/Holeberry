import Foundation

/// What the connection card shows for one server.
///
/// Pure display logic: the saved config and the latest connection state go in,
/// values come out. Copy stays in the app.
public struct ConnectionCardModel: Sendable {
  /// What the card's fix control does.
  public enum FixAction: Equatable, Sendable {
    case certificate
    case retry
    case edit
    case reauthenticate
  }

  /// The card's second line, before copy is applied.
  public enum Subtitle: Equatable, Sendable {
    case authFailure(AuthFailureReason)
    case unreachable(Date?)
    /// `nil` when the URL cannot produce a `CertificateIssue`; the app falls
    /// back to its default certificate text.
    case certificate(CertificateIssue?)
    case link(host: String)
  }

  public let config: ServerConfig
  public let state: ServerConnectionState?

  public init(config: ServerConfig, state: ServerConnectionState?) {
    self.config = config
    self.state = state
  }

  /// The saved label, or the host when the label is nil.
  ///
  /// An empty label wins: the card shows it as-is (row 49).
  public var displayName: String {
    config.label ?? hostname
  }

  /// The host of the saved URL; the raw URL when it has no parsable host.
  public var hostname: String {
    URLComponents(string: config.url)?.host ?? config.url
  }

  public var versionLabel: String {
    config.capabilities.kindLabel
  }

  public var dotColor: ServerStatusColor {
    switch state {
    case .healthy: return .healthy
    case .authError, .certificateRejected: return .offline
    case .unreachable, nil: return .inactive
    }
  }

  /// Only a healthy server pulses.
  public var isPulsing: Bool {
    state == .healthy
  }

  public var isErrorState: Bool {
    switch state {
    case .authError, .unreachable, .certificateRejected: return true
    case .healthy, nil: return false
    }
  }

  /// The fix control's action.
  ///
  /// A healthy or unknown server falls through to re-authentication, matching
  /// the card's accessibility action (rows 55-57).
  public func fixAction(retryFailed: Bool) -> FixAction {
    switch state {
    case .certificateRejected: return .certificate
    case .unreachable where retryFailed: return .edit
    case .unreachable: return .retry
    case .authError, .healthy, nil: return .reauthenticate
    }
  }

  public var subtitle: Subtitle {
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

  /// The Pi-hole web UI URL.
  ///
  /// The saved URL is used verbatim, so a trailing slash gives a double slash
  /// (row 62).
  public var webUIURL: String {
    config.url + "/admin"
  }

  /// Whether a manual retry that returned `result` leaves the card in its
  /// failed-retry state (row 58).
  public static func retryFailed(after result: ServerConnectionState?) -> Bool {
    result != .healthy
  }
}

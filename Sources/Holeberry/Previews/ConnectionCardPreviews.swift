import Foundation
import HoleberryCore
import SwiftUI

#Preview("Server row · All states") {
  ConnectionCardPreviewGallery()
}

enum ConnectionCardPreviewState: String, CaseIterable, Identifiable, Sendable {
  case missingCredential
  case passwordMayHaveChanged
  case authenticationFailed
  case totpRequired
  case rateLimited
  case sessionLimitReached
  case checkingSignIn
  case certificateChanged
  case certificateUntrusted
  case insecureRedirect
  case unknownCertificateIssue
  case unreachableNeverSeen
  case unreachableLastSeen
  case unreachableRetryFailed
  case healthy
  case notCheckedYet
  case longHost
  case longestHint
  case longestButton

  var id: String { rawValue }

  var title: String {
    switch self {
    case .missingCredential: "No saved password"
    case .passwordMayHaveChanged: "Password may have changed"
    case .authenticationFailed: "Authentication failed"
    case .totpRequired: "Two-factor is on"
    case .rateLimited: "Rate limited"
    case .sessionLimitReached: "Session limit reached"
    case .checkingSignIn: "Checking sign-in"
    case .certificateChanged: "Certificate changed"
    case .certificateUntrusted: "Certificate not trusted"
    case .insecureRedirect: "HTTP server"
    case .unknownCertificateIssue: "Invalid server URL"
    case .unreachableNeverSeen: "Unreachable, never seen"
    case .unreachableLastSeen: "Unreachable, last seen 59 minutes ago"
    case .unreachableRetryFailed: "Retry failed"
    case .healthy: "Healthy"
    case .notCheckedYet: "Not checked yet"
    case .longHost: "Long host"
    case .longestHint: "Longest hint"
    case .longestButton: "Longest button"
    }
  }

  var config: ServerConfig {
    switch self {
    case .certificateChanged:
      Self.pinnedHTTPSConfig
    case .certificateUntrusted:
      Self.untrustedHTTPSConfig
    case .unknownCertificateIssue:
      Self.emptyURLConfig
    case .longHost, .longestHint:
      Self.worstCaseConfig
    case .longestButton:
      Self.worstCaseInsecureConfig
    case .missingCredential, .passwordMayHaveChanged, .authenticationFailed, .totpRequired,
      .rateLimited, .sessionLimitReached, .checkingSignIn, .insecureRedirect,
      .unreachableNeverSeen, .unreachableLastSeen, .unreachableRetryFailed, .healthy,
      .notCheckedYet:
      Self.defaultConfig
    }
  }

  var state: ServerConnectionState? {
    switch self {
    case .missingCredential:
      .authError(reason: .missingCredential)
    case .passwordMayHaveChanged, .longestHint:
      .authError(reason: .passwordMayHaveChanged)
    case .authenticationFailed:
      .authError(reason: .authenticationFailed)
    case .totpRequired:
      .authError(reason: .totpRequired)
    case .rateLimited:
      .authError(reason: .rateLimited)
    case .sessionLimitReached:
      .authError(reason: .sessionLimitReached)
    case .checkingSignIn:
      .authError(reason: .passwordMayHaveChanged)
    case .certificateChanged, .certificateUntrusted, .insecureRedirect, .unknownCertificateIssue,
      .longestButton:
      .certificateRejected(lastSeen: nil)
    case .unreachableNeverSeen, .unreachableRetryFailed:
      .unreachable(lastSeen: nil)
    case .unreachableLastSeen:
      .unreachable(lastSeen: Date().addingTimeInterval(-59 * 60))
    case .healthy, .longHost:
      .healthy
    case .notCheckedYet:
      nil
    }
  }

  var isChecking: Bool {
    self == .checkingSignIn
  }

  var retryFailed: Bool {
    self == .unreachableRetryFailed
  }

  private static let defaultConfig = ServerConfig(
    label: "Home",
    icon: "house.fill",
    url: "http://pi.hole",
    kind: .pihole(.v6)
  )

  private static let pinnedHTTPSConfig = ServerConfig(
    label: "Home",
    icon: "house.fill",
    url: "https://pi.hole",
    kind: .pihole(.v6),
    trust: .pinned(sha256: "preview")
  )

  private static let untrustedHTTPSConfig = ServerConfig(
    label: "Home",
    icon: "house.fill",
    url: "https://pi.hole",
    kind: .pihole(.v6)
  )

  private static let emptyURLConfig = ServerConfig(
    label: "Home",
    icon: "house.fill",
    url: "",
    kind: .pihole(.v6)
  )

  private static let worstCaseConfig = ServerConfig(
    label: "Basement Pi-hole Two",
    icon: "house.fill",
    url: "https://pihole-basement.internal.example.com",
    kind: .pihole(.v6)
  )

  private static let worstCaseInsecureConfig = ServerConfig(
    label: "Basement Pi-hole Two",
    icon: "house.fill",
    url: "http://pihole-basement.internal.example.com",
    kind: .pihole(.v6)
  )
}

struct ConnectionCardPreviewGallery: View {
  /// Settings is 580 pt wide and the sidebar takes at most 160 pt.
  private static let settingsDetailWidth: CGFloat = 420
  private static let galleryHeight: CGFloat = 900

  private static let signInStates: [ConnectionCardPreviewState] = [
    .passwordMayHaveChanged,
    .missingCredential,
    .authenticationFailed,
    .totpRequired,
    .rateLimited,
    .sessionLimitReached,
    .checkingSignIn
  ]

  private static let certificateAndUnreachableStates: [ConnectionCardPreviewState] = [
    .certificateChanged,
    .certificateUntrusted,
    .insecureRedirect,
    .unknownCertificateIssue,
    .unreachableNeverSeen,
    .unreachableLastSeen,
    .unreachableRetryFailed
  ]

  private static let normalAndWorstCaseStates: [ConnectionCardPreviewState] = [
    .healthy,
    .notCheckedYet,
    .longHost,
    .longestHint,
    .longestButton
  ]

  var body: some View {
    HStack(alignment: .top) {
      column(Self.signInStates)
      column(Self.certificateAndUnreachableStates)
      column(Self.normalAndWorstCaseStates)
    }
  }

  private func column(_ states: [ConnectionCardPreviewState]) -> some View {
    Form {
      ForEach(states) { state in
        Section(state.title) {
          ConnectionCardView(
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
        }
      }
    }
    .formStyle(.grouped)
    .frame(width: Self.settingsDetailWidth, height: Self.galleryHeight)
  }
}

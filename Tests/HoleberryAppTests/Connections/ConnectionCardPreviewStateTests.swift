import Foundation
import HoleberryCore
import Testing

@MainActor
@Suite("Connection card preview states")
struct ConnectionCardPreviewStateTests {
  @Test("every state shows its fix button")
  func everyStateShowsItsFixButton() {
    let expected: [(state: ConnectionCardPreviewState, button: String?)] = [
      (.passwordMayHaveChanged, "Sign In…"),
      (.missingCredential, "Sign In…"),
      (.authenticationFailed, "Sign In…"),
      (.totpRequired, "Sign In…"),
      (.rateLimited, "Sign In…"),
      (.sessionLimitReached, "Sign In…"),
      (.checkingSignIn, "Sign In…"),
      (.certificateChanged, "Trust…"),
      (.certificateUntrusted, "Trust…"),
      (.insecureRedirect, "Use HTTPS…"),
      (.unknownCertificateIssue, "Fix"),
      (.unreachableNeverSeen, "Retry"),
      (.unreachableLastSeen, "Retry"),
      (.unreachableRetryFailed, "Edit…"),
      (.healthy, nil),
      (.notCheckedYet, nil),
      (.longHost, nil),
      (.longestHint, "Sign In…"),
      (.longestButton, "Use HTTPS…")
    ]

    #expect(expected.count == ConnectionCardPreviewState.allCases.count)
    for state in ConnectionCardPreviewState.allCases {
      #expect(expected.contains { $0.state == state })
    }
    for row in expected {
      let model = ConnectionCardView.Model(config: row.state.config, state: row.state.state)
      #expect(
        ConnectionCardView.fixButtonShortTitle(for: model, retryFailed: row.state.retryFailed)
          == row.button,
        "\(row.state)"
      )
    }
  }

  @Test("every state has an icon")
  func everyStateHasAnIcon() {
    for state in ConnectionCardPreviewState.allCases {
      #expect(state.config.icon != nil, "\(state)")
    }
  }

  @Test("every sign-in failure has a state")
  func everySignInFailureHasAState() {
    let reasons: [AuthFailureReason] = [
      .missingCredential,
      .passwordMayHaveChanged,
      .authenticationFailed,
      .totpRequired,
      .rateLimited,
      .sessionLimitReached
    ]

    for reason in reasons {
      #expect(previewState(for: reason).state == .authError(reason: reason))
    }
  }

  @Test("the worst-case name uses the full limit")
  func worstCaseNameUsesTheFullLimit() {
    #expect(ConnectionCardPreviewState.longestHint.config.label?.count == 20)
  }

  private func previewState(for reason: AuthFailureReason) -> ConnectionCardPreviewState {
    switch reason {
    case .missingCredential: .missingCredential
    case .passwordMayHaveChanged: .passwordMayHaveChanged
    case .authenticationFailed: .authenticationFailed
    case .totpRequired: .totpRequired
    case .rateLimited: .rateLimited
    case .sessionLimitReached: .sessionLimitReached
    }
  }
}

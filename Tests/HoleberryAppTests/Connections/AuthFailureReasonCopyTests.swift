import HoleberryCore
import Testing

@MainActor
@Suite("Auth failure reason copy")
struct AuthFailureReasonCopyTests {
  @Test("row 81: every reason has its subtitle")
  func subtitleText() {
    #expect(AuthFailureReason.missingCredential.subtitleText == "No saved credential")
    #expect(AuthFailureReason.passwordMayHaveChanged.subtitleText == "Password may have changed")
    #expect(AuthFailureReason.authenticationFailed.subtitleText == "Authentication failed")
    #expect(AuthFailureReason.totpRequired.subtitleText == "TOTP required — use an app password")
    #expect(AuthFailureReason.rateLimited.subtitleText == "Login rate limited — try again later")
    #expect(
      AuthFailureReason.sessionLimitReached.subtitleText
        == "Session limit reached — sign out elsewhere"
    )
  }
}

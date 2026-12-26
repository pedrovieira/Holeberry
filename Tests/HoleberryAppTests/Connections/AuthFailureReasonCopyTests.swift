import HoleberryCore
import Testing

@MainActor
@Suite("Auth failure reason copy")
struct AuthFailureReasonCopyTests {
  @Test("every reason has its subtitle")
  func subtitleText() {
    #expect(AuthFailureReason.missingCredential.subtitleText == "No saved password or token")
    #expect(AuthFailureReason.passwordMayHaveChanged.subtitleText == "Password may have changed")
    #expect(AuthFailureReason.authenticationFailed.subtitleText == "Couldn't sign in")
    #expect(AuthFailureReason.totpRequired.subtitleText == "Two-factor is on. Use an app password.")
    #expect(AuthFailureReason.rateLimited.subtitleText == "Too many sign-in attempts. Try again later.")
    #expect(
      AuthFailureReason.sessionLimitReached.subtitleText
        == "Session limit reached — sign out elsewhere"
    )
  }
}

import HoleberryCore

extension AuthFailureReason {
  /// Subtitle copy shown under the server name when authentication fails.
  /// Localized here, in the app layer — never in the package.
  var subtitleText: String {
    switch self {
    case .passwordMayHaveChanged:
      return String(localized: "Password may have changed")
    case .missingCredential:
      return String(localized: "No saved password or token")
    case .authenticationFailed:
      return String(localized: "Couldn't sign in")
    case .totpRequired:
      return String(localized: "Two-factor is on. Use an app password.")
    case .rateLimited:
      return String(localized: "Too many sign-in attempts. Try again later.")
    case .sessionLimitReached:
      return String(localized: "Session limit reached — sign out elsewhere")
    }
  }

  var shortSubtitleText: String {
    switch self {
    case .totpRequired:
      return String(localized: "Use an app password")
    case .rateLimited:
      return String(localized: "Too many attempts. Try later")
    case .sessionLimitReached:
      return String(localized: "Session limit reached")
    case .passwordMayHaveChanged, .missingCredential, .authenticationFailed:
      return subtitleText
    }
  }
}

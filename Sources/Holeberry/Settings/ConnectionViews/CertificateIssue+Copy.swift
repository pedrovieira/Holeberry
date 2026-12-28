import Foundation
import HoleberryCore

// MARK: - Certificate issue copy

extension CertificateIssue {
  /// The Settings row subtitle.
  var cardSubtitle: String {
    switch self {
    case .certificateChanged:
      return String(localized: "Certificate changed")
    case .certificateUntrusted:
      return String(localized: "Certificate not trusted")
    case .insecureRedirect:
      return String(localized: "HTTPS certificate not trusted")
    }
  }

  /// The Settings row's fix button.
  var cardActionTitle: String {
    switch self {
    case .certificateChanged:
      return String(localized: "Trust New Certificate…")
    case .certificateUntrusted:
      return String(localized: "Trust Certificate…")
    case .insecureRedirect:
      return String(localized: "Use HTTPS…")
    }
  }

  var shortCardSubtitle: String {
    switch self {
    case .insecureRedirect:
      return String(localized: "Certificate not trusted")
    case .certificateChanged, .certificateUntrusted:
      return cardSubtitle
    }
  }

  var shortCardActionTitle: String {
    switch self {
    case .certificateChanged, .certificateUntrusted:
      return String(localized: "Trust…")
    case .insecureRedirect:
      return cardActionTitle
    }
  }

  /// The menu bar recovery item; it only opens Settings.
  var menuBarActionTitle: String {
    switch self {
    case .certificateChanged:
      return String(localized: "Certificate Changed — Open Settings…")
    case .certificateUntrusted:
      return String(localized: "Certificate Not Trusted — Open Settings…")
    case .insecureRedirect:
      return String(localized: "Use HTTPS — Open Settings…")
    }
  }
}

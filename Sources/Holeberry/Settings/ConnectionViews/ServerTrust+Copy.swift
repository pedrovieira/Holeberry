import Foundation
import HoleberryCore

// MARK: - Trust prompt copy

extension ServerTrust {
  /// The first-trust prompt shared by the connection sheet and the connection list.
  static func firstTrustPromptMessage(fingerprint: String) -> String {
    String(
      localized: """
        This server uses a self-signed certificate. Check that this SHA-256 fingerprint \
        matches the certificate on your Pi-hole:

        \(ServerTrust.formattedFingerprint(fingerprint))
        """
    )
  }
}

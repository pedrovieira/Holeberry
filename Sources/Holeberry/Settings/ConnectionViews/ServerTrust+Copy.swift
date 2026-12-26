import Foundation
import HoleberryCore

// MARK: - Trust prompt copy

extension ServerTrust {
  /// The first-trust prompt shared by the connection sheet and the connection list.
  static func firstTrustPromptMessage(fingerprint: String) -> String {
    String(
      localized: """
        macOS can't verify this server. Trust it only if this SHA-256 fingerprint \
        matches the one on your Pi-hole:

        \(ServerTrust.formattedFingerprint(fingerprint))
        """
    )
  }
}

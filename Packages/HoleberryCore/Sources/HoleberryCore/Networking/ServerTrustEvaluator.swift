import CryptoKit
import Foundation
import Security

/// Pure TLS trust policy for one server.
///
/// The system evaluates first. A certificate the system rejects is accepted only
/// when its leaf fingerprint matches the server's saved pin.
enum ServerTrustEvaluator {
  enum Decision: Equatable, Sendable {
    case acceptPinned
    case performDefaultHandling
  }

  static func decide(systemTrusted: Bool, leafSHA256: String?, pin: String?) -> Decision {
    guard !systemTrusted, let leafSHA256, let pin, leafSHA256 == pin else {
      return .performDefaultHandling
    }
    return .acceptPinned
  }

  /// Returns the lowercase hex SHA-256 fingerprint of DER certificate data.
  static func sha256Hex(of certificateData: Data) -> String {
    SHA256.hash(data: certificateData)
      .map { String(format: "%02x", $0) }
      .joined()
  }

  /// Returns the leaf certificate's fingerprint, or nil when the chain is empty.
  static func leafSHA256(of trust: SecTrust) -> String? {
    guard let chain = SecTrustCopyCertificateChain(trust) as? [SecCertificate],
      let leaf = chain.first
    else {
      return nil
    }
    return sha256Hex(of: SecCertificateCopyData(leaf) as Data)
  }
}

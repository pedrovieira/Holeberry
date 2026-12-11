import Foundation
import Security

/// URL session delegate that applies evaluate-first TLS trust for one host.
///
/// The system validates first. Only when the system rejects the certificate and
/// its leaf SHA-256 matches the saved pin does the delegate accept it.
public final class CertificateTrustDelegate: NSObject, URLSessionDelegate, @unchecked Sendable {
  private let host: String?
  private let pinnedCertificateSHA256: String?

  public init(host: String?, pinnedCertificateSHA256: String?) {
    self.host = host
    self.pinnedCertificateSHA256 = pinnedCertificateSHA256
  }

  public func urlSession(
    _ session: URLSession,
    didReceive challenge: URLAuthenticationChallenge,
    completionHandler: @escaping (URLSession.AuthChallengeDisposition, URLCredential?) -> Void
  ) {
    let protectionSpace = challenge.protectionSpace
    guard protectionSpace.authenticationMethod == NSURLAuthenticationMethodServerTrust,
      let host,
      protectionSpace.host.caseInsensitiveCompare(host) == .orderedSame,
      let serverTrust = protectionSpace.serverTrust
    else {
      completionHandler(.performDefaultHandling, nil)
      return
    }

    var error: CFError?
    let systemTrusted = SecTrustEvaluateWithError(serverTrust, &error)
    let decision = ServerTrustEvaluator.decide(
      systemTrusted: systemTrusted,
      leafSHA256: ServerTrustEvaluator.leafSHA256(of: serverTrust),
      pin: pinnedCertificateSHA256
    )
    switch decision {
    case .acceptPinned:
      completionHandler(.useCredential, URLCredential(trust: serverTrust))
    case .performDefaultHandling:
      completionHandler(.performDefaultHandling, nil)
    }
  }
}

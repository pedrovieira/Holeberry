import Foundation
import Security

/// Reads the leaf certificate fingerprint of an HTTPS server that the system
/// does not trust.
public protocol CertificateProbing: Sendable {
  /// Returns nil for http URLs and for system-trusted HTTPS certificates.
  /// Returns the lowercase hex leaf fingerprint when the system rejects the
  /// certificate.
  func untrustedCertificateSHA256(for url: URL) async throws -> String?
}

/// Production probe: one throwaway request per call on an ephemeral session.
public struct ConcreteCertificateProbe: CertificateProbing {
  public init() {}

  public func untrustedCertificateSHA256(for url: URL) async throws -> String? {
    guard url.scheme?.lowercased() == "https" else { return nil }

    let state = CertificateProbeState()
    let configuration = URLSessionConfiguration.ephemeral
    configuration.timeoutIntervalForRequest = 10
    configuration.timeoutIntervalForResource = 10
    let session = URLSession(
      configuration: configuration,
      delegate: CertificateProbeDelegate(host: url.host, state: state),
      delegateQueue: nil
    )
    defer { session.invalidateAndCancel() }

    var request = URLRequest(url: url)
    request.httpMethod = "HEAD"
    request.timeoutInterval = 10

    do {
      _ = try await session.data(for: request)
    } catch {
      return try CertificateProbeResult.fingerprint(
        outcome: state.outcome,
        transportError: error
      )
    }
    return try CertificateProbeResult.fingerprint(
      outcome: state.outcome,
      transportError: nil
    )
  }
}

/// The values recorded during the probe's TLS challenge.
struct CertificateProbeOutcome: Sendable {
  let systemTrusted: Bool
  let leafSHA256: String?
}

/// Resolves a probe's recorded TLS outcome against its request result.
enum CertificateProbeResult {
  /// Returns the pin for a certificate the system rejected. A TLS outcome
  /// recorded before a transport failure still decides the result, so a proxy
  /// that resets the HEAD request cannot discard a completed handshake.
  static func fingerprint(
    outcome: CertificateProbeOutcome?,
    transportError: (any Error)?
  ) throws -> String? {
    if let outcome {
      return outcome.systemTrusted ? nil : outcome.leafSHA256
    }
    if let transportError {
      throw ServerError.transport(transportError)
    }
    return nil
  }
}

/// Lock-protected handoff from the delegate queue to the async caller.
private final class CertificateProbeState: @unchecked Sendable {
  private let lock = NSLock()
  private var storedOutcome: CertificateProbeOutcome?

  func record(_ outcome: CertificateProbeOutcome) {
    lock.withLock { storedOutcome = outcome }
  }

  var outcome: CertificateProbeOutcome? {
    lock.withLock { storedOutcome }
  }
}

/// Accepts a rejected certificate only so the probe can complete and record it.
private final class CertificateProbeDelegate: NSObject, URLSessionDelegate, @unchecked Sendable {
  private let host: String?
  private let state: CertificateProbeState

  init(host: String?, state: CertificateProbeState) {
    self.host = host
    self.state = state
  }

  func urlSession(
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
    state.record(
      CertificateProbeOutcome(
        systemTrusted: systemTrusted,
        leafSHA256: ServerTrustEvaluator.leafSHA256(of: serverTrust)
      )
    )
    if systemTrusted {
      completionHandler(.performDefaultHandling, nil)
    } else {
      completionHandler(.useCredential, URLCredential(trust: serverTrust))
    }
  }

  /// The probe sends exactly one request; a redirect is not followed.
  func urlSession(
    _ session: URLSession,
    task: URLSessionTask,
    willPerformHTTPRedirection response: HTTPURLResponse,
    newRequest request: URLRequest,
    completionHandler: @escaping (URLRequest?) -> Void
  ) {
    completionHandler(nil)
  }
}

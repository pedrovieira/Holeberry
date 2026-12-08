import Foundation
import Security
import os

/// Reads the leaf certificate fingerprint of an HTTPS server that the system
/// does not trust.
public protocol CertificateProbing: Sendable {
  /// Returns nil for http URLs and for system-trusted HTTPS certificates.
  /// Returns the lowercase hex leaf fingerprint when the system rejects the
  /// certificate.
  func untrustedCertificateSHA256(for url: URL) async throws -> String?
}

/// Production probe: one throwaway connection per call on an ephemeral session.
/// It sends no HTTP request.
public struct ConcreteCertificateProbe: CertificateProbing {
  /// The probe reads the certificate during the TLS handshake, so it never
  /// needs the HTTP response. The timeout caps a handshake that stalls and
  /// must not consume the caller's add-server budget.
  static let timeout: TimeInterval = 5

  public init() {}

  public func untrustedCertificateSHA256(for url: URL) async throws -> String? {
    guard url.scheme?.lowercased() == "https" else { return nil }

    let recordedOutcome = OSAllocatedUnfairLock<CertificateProbeOutcome?>(initialState: nil)
    let configuration = URLSessionConfiguration.ephemeral
    configuration.timeoutIntervalForRequest = Self.timeout
    configuration.timeoutIntervalForResource = Self.timeout
    let session = URLSession(
      configuration: configuration,
      delegate: CertificateProbeDelegate(host: url.host, outcome: recordedOutcome),
      delegateQueue: nil
    )
    defer { session.invalidateAndCancel() }

    var request = URLRequest(url: url)
    request.timeoutInterval = Self.timeout

    var transportError: (any Error)?
    do {
      _ = try await session.data(for: request)
    } catch {
      transportError = error
    }

    return try CertificateProbeResult.fingerprint(
      callerCancelled: Task.isCancelled,
      outcome: recordedOutcome.withLock { $0 },
      transportError: transportError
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
  /// A caller cancellation always wins, so dismissing the sheet or hitting
  /// the add-server timeout throws even after a complete handshake. A TLS
  /// outcome recorded before a transport failure still decides the result, so
  /// the cancellation error that follows the cancelled challenge cannot
  /// discard the handshake.
  static func fingerprint(
    callerCancelled: Bool = false,
    outcome: CertificateProbeOutcome?,
    transportError: (any Error)?
  ) throws -> String? {
    if callerCancelled {
      throw CancellationError()
    }
    if let outcome {
      return outcome.systemTrusted ? nil : outcome.leafSHA256
    }
    if let transportError {
      throw ServerError.transport(transportError)
    }
    return nil
  }
}

/// Records the system-trust result and leaf fingerprint for the probed host's
/// server-trust challenge. Every challenge is cancelled, including ones this
/// delegate does not record, so the probe sends no HTTP request on any path.
final class CertificateProbeDelegate: NSObject, URLSessionTaskDelegate, Sendable {
  private let host: String?
  private let outcome: OSAllocatedUnfairLock<CertificateProbeOutcome?>

  init(host: String?, outcome: OSAllocatedUnfairLock<CertificateProbeOutcome?>) {
    self.host = host
    self.outcome = outcome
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
      completionHandler(.cancelAuthenticationChallenge, nil)
      return
    }

    var error: CFError?
    let systemTrusted = SecTrustEvaluateWithError(serverTrust, &error)
    let probeOutcome = CertificateProbeOutcome(
      systemTrusted: systemTrusted,
      leafSHA256: ServerTrustEvaluator.leafSHA256(of: serverTrust)
    )
    outcome.withLock { $0 = probeOutcome }
    // Record first: the cancel ends the task, so `data(for:)` can return
    // before any line after the completion handler runs.
    completionHandler(.cancelAuthenticationChallenge, nil)
  }
}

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
  /// The probe reads the certificate during the TLS handshake, so it never
  /// needs the HTTP response. A proxy that completes the handshake and then
  /// stalls the HEAD request must not consume the caller's add-server budget.
  static let timeout: TimeInterval = 5

  public init() {}

  public func untrustedCertificateSHA256(for url: URL) async throws -> String? {
    guard url.scheme?.lowercased() == "https" else { return nil }

    let state = CertificateProbeState()
    let configuration = URLSessionConfiguration.ephemeral
    configuration.timeoutIntervalForRequest = Self.timeout
    configuration.timeoutIntervalForResource = Self.timeout
    let session = URLSession(
      configuration: configuration,
      delegate: CertificateProbeDelegate(host: url.host, state: state),
      delegateQueue: nil
    )
    defer { session.invalidateAndCancel() }

    var request = URLRequest(url: url)
    request.httpMethod = "HEAD"
    request.timeoutInterval = Self.timeout

    let task = session.dataTask(with: request)
    defer { task.cancel() }

    let completion = await withTaskCancellationHandler {
      if !Task.isCancelled {
        task.resume()
      }
      return await state.wait()
    } onCancel: {
      task.cancel()
      state.cancel()
    }

    return try CertificateProbeResult.fingerprint(
      callerCancelled: Task.isCancelled || completion.callerCancelled,
      outcome: completion.outcome,
      transportError: completion.transportError
    )
  }
}

/// The values recorded during the probe's TLS challenge.
struct CertificateProbeOutcome: Sendable {
  let systemTrusted: Bool
  let leafSHA256: String?
}

/// The first terminal fact a probe learned: the TLS outcome, a transport
/// failure, or the caller's cancellation.
struct CertificateProbeCompletion: Sendable {
  let outcome: CertificateProbeOutcome?
  let transportError: (any Error)?
  let callerCancelled: Bool
}

/// Resolves a probe's recorded TLS outcome against its request result.
enum CertificateProbeResult {
  /// A caller cancellation always wins, so dismissing the sheet or hitting
  /// the add-server timeout throws even after a complete handshake. A TLS
  /// outcome recorded before a transport failure still decides the result, so
  /// a proxy that resets the HEAD request cannot discard the handshake.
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

/// Lock-protected handoff from the delegate queue to the async caller. The
/// first terminal event resumes the waiter exactly once; later events, such as
/// the probe's own request cancellation, are ignored.
final class CertificateProbeState: @unchecked Sendable {
  private let lock = NSLock()
  private var storedCompletion: CertificateProbeCompletion?
  private var waiter: CheckedContinuation<CertificateProbeCompletion, Never>?

  /// The delegate records the outcome right after it completes the challenge.
  func record(_ outcome: CertificateProbeOutcome) {
    complete(
      CertificateProbeCompletion(outcome: outcome, transportError: nil, callerCancelled: false))
  }

  /// The request ended before a TLS outcome was recorded.
  func finish(transportError: (any Error)?) {
    complete(
      CertificateProbeCompletion(outcome: nil, transportError: transportError, callerCancelled: false))
  }

  /// The caller's task was cancelled before the request ended.
  func cancel() {
    complete(
      CertificateProbeCompletion(outcome: nil, transportError: nil, callerCancelled: true))
  }

  func wait() async -> CertificateProbeCompletion {
    await withCheckedContinuation { continuation in
      let stored = lock.withLock { () -> CertificateProbeCompletion? in
        if let storedCompletion {
          return storedCompletion
        }
        waiter = continuation
        return nil
      }
      if let stored {
        continuation.resume(returning: stored)
      }
    }
  }

  private func complete(_ completion: CertificateProbeCompletion) {
    let pendingWaiter: CheckedContinuation<CertificateProbeCompletion, Never>? = lock.withLock {
      guard storedCompletion == nil else { return nil }
      storedCompletion = completion
      let waiter = self.waiter
      self.waiter = nil
      return waiter
    }
    pendingWaiter?.resume(returning: completion)
  }
}

/// Accepts a rejected certificate only so the probe can complete and record it.
final class CertificateProbeDelegate: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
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
    if systemTrusted {
      completionHandler(.performDefaultHandling, nil)
    } else {
      completionHandler(.useCredential, URLCredential(trust: serverTrust))
    }
    // Wakes the probe only after the challenge callback returns, so the caller
    // never tears the session down from inside this callback.
    state.record(
      CertificateProbeOutcome(
        systemTrusted: systemTrusted,
        leafSHA256: ServerTrustEvaluator.leafSHA256(of: serverTrust)
      )
    )
  }

  /// The request finished without a TLS outcome (connection failure, timeout,
  /// or a plain HTTP response).
  func urlSession(
    _ session: URLSession,
    task: URLSessionTask,
    didCompleteWithError error: (any Error)?
  ) {
    state.finish(transportError: error)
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

import Foundation
import HoleberryCore

/// Configurable mock implementing `CertificateProbing` with stub injection and
/// call tracking. State is locked because concurrent probes are valid: a URL
/// edit's refresh can run beside a poll-tick backfill.
public final class MockCertificateProbe: CertificateProbing, @unchecked Sendable {
  private let lock = NSLock()
  private var stub: Result<String?, any Error> = .success(nil)
  private var handler: (@Sendable (URL) async throws -> String?)?
  private var callCount = 0
  private var lastURL: URL?

  public init() {}

  public var untrustedCertificateSHA256Stub: Result<String?, any Error> {
    get { lock.withLock { stub } }
    set { lock.withLock { stub = newValue } }
  }

  /// Optional handler; takes precedence over the stub.
  public var untrustedCertificateSHA256Handler: (@Sendable (URL) async throws -> String?)? {
    get { lock.withLock { handler } }
    set { lock.withLock { handler = newValue } }
  }

  public var untrustedCertificateSHA256CallCount: Int {
    lock.withLock { callCount }
  }

  public var untrustedCertificateSHA256LastURL: URL? {
    lock.withLock { lastURL }
  }

  public func untrustedCertificateSHA256(for url: URL) async throws -> String? {
    let handler = lock.withLock {
      callCount += 1
      lastURL = url
      return self.handler
    }
    if let handler {
      return try await handler(url)
    }
    return try lock.withLock { try stub.get() }
  }
}

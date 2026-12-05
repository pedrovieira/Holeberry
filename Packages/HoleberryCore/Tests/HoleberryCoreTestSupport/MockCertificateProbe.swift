import Foundation
import HoleberryCore

/// Configurable mock implementing `CertificateProbing` with stub injection and
/// call tracking.
public final class MockCertificateProbe: CertificateProbing, @unchecked Sendable {
  public var untrustedCertificateSHA256Stub: Result<String?, any Error> = .success(nil)
  /// Optional handler; takes precedence over the stub.
  public var untrustedCertificateSHA256Handler: (@Sendable (URL) async throws -> String?)?
  public private(set) var untrustedCertificateSHA256CallCount = 0
  public private(set) var untrustedCertificateSHA256LastURL: URL?

  public init() {}

  public func untrustedCertificateSHA256(for url: URL) async throws -> String? {
    untrustedCertificateSHA256CallCount += 1
    untrustedCertificateSHA256LastURL = url
    if let untrustedCertificateSHA256Handler {
      return try await untrustedCertificateSHA256Handler(url)
    }
    return try untrustedCertificateSHA256Stub.get()
  }
}

import Foundation

@testable import HoleberryCore

/// Configurable mock implementing `PiholeVersionDetecting` with stub injection and
/// call-count tracking.
final class MockPiholeVersionDetector: PiholeVersionDetecting, @unchecked Sendable {
  var detectStub: Result<ServerVersion, any Error> = .success(.v6)
  /// Optional handler; takes precedence over `detectStub`.
  var detectHandler: (@Sendable () async throws -> ServerVersion)?
  private(set) var detectCallCount = 0
  private(set) var detectLastBaseURL: URL?

  func detect(baseURL: URL, session: any HTTPRequestable) async throws -> ServerVersion {
    detectCallCount += 1
    detectLastBaseURL = baseURL
    if let detectHandler {
      return try await detectHandler()
    }
    return try detectStub.get()
  }
}

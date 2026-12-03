import Foundation
import HoleberryCore

/// Configurable mock implementing `PiholeVersionDetecting` with stub injection and
/// call-count tracking.
public final class MockPiholeVersionDetector: PiholeVersionDetecting, @unchecked Sendable {
  public var detectStub: Result<ServerVersion, any Error> = .success(.v6)
  public private(set) var detectCallCount = 0
  public private(set) var detectLastBaseURL: URL?

  public init() {}

  public func detect(baseURL: URL, session: any HTTPRequestable) async throws -> ServerVersion {
    detectCallCount += 1
    detectLastBaseURL = baseURL
    return try detectStub.get()
  }
}

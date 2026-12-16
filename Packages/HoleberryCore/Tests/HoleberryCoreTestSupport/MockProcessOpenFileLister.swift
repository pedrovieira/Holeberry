import Foundation
import HoleberryCore

/// Configurable mock implementing `ProcessOpenFileListing` for unit tests.
public final class MockProcessOpenFileLister: ProcessOpenFileListing {
  /// The result returned when no handler is set.
  public var openFilePathsStub: Result<[String], any Error> = .success([])

  /// Per-call override, used before the stub when set.
  public var openFilePathsHandler: ((pid_t) throws -> [String])?

  /// Tracks how many times `openFilePaths` was called.
  public private(set) var openFilePathsCallCount = 0

  /// The process identifier passed to the last `openFilePaths` call.
  public private(set) var openFilePathsLastArgs: pid_t?

  public init() {}

  public func openFilePaths(processIdentifier: pid_t) throws -> [String] {
    openFilePathsCallCount += 1
    openFilePathsLastArgs = processIdentifier
    if let openFilePathsHandler {
      return try openFilePathsHandler(processIdentifier)
    }
    return try openFilePathsStub.get()
  }
}

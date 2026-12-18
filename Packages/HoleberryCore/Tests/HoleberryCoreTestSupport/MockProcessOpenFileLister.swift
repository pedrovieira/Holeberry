import Foundation
import HoleberryCore

/// Configurable mock implementing `ProcessOpenFileListing` for unit tests.
public final class MockProcessOpenFileLister: ProcessOpenFileListing, @unchecked Sendable {
  private let lock = NSLock()
  private var openFilePathsStubStorage: Result<[String], any Error> = .success([])
  private var openFilePathsHandlerStorage: (@Sendable (pid_t) throws -> [String])?
  private var openFilePathsCallCountStorage = 0
  private var openFilePathsLastArgsStorage: pid_t?

  /// The result returned when no handler is set.
  public var openFilePathsStub: Result<[String], any Error> {
    get { lock.withLock { openFilePathsStubStorage } }
    set { lock.withLock { openFilePathsStubStorage = newValue } }
  }

  /// Per-call override, used before the stub when set.
  public var openFilePathsHandler: (@Sendable (pid_t) throws -> [String])? {
    get { lock.withLock { openFilePathsHandlerStorage } }
    set { lock.withLock { openFilePathsHandlerStorage = newValue } }
  }

  /// Tracks how many times `openFilePaths` was called.
  public var openFilePathsCallCount: Int {
    lock.withLock { openFilePathsCallCountStorage }
  }

  /// The process identifier passed to the last `openFilePaths` call.
  public var openFilePathsLastArgs: pid_t? {
    lock.withLock { openFilePathsLastArgsStorage }
  }

  public init() {}

  public func openFilePaths(processIdentifier: pid_t) throws -> [String] {
    let (handler, stub) = lock.withLock {
      openFilePathsCallCountStorage += 1
      openFilePathsLastArgsStorage = processIdentifier
      return (openFilePathsHandlerStorage, openFilePathsStubStorage)
    }
    if let handler {
      return try handler(processIdentifier)
    }
    return try stub.get()
  }
}

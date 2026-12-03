import Foundation
import HoleberryCore

/// Configurable app-only migration mock.
@MainActor
public final class MockStorageLegacyMigrator: StorageLegacyMigrating {
  public var resultStub: Result<StorageLegacyMigrationResult, any Error>?
  public private(set) var runIfNeededCallCount = 0

  public init() {}

  public func runIfNeeded() throws -> StorageLegacyMigrationResult {
    runIfNeededCallCount += 1
    guard let resultStub else { throw MockStorageLegacyMigratorError.notStubbed }
    return try resultStub.get()
  }
}

private enum MockStorageLegacyMigratorError: Error {
  case notStubbed
}

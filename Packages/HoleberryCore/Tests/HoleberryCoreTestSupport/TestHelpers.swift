import Defaults
import Foundation
import HoleberryCore
import Testing

/// Shared JSON encoder/decoder instances for tests.
/// Using a single instance avoids re-creating these lightweight but commonly-used objects.
public enum TestJSON {
  public static let encoder: JSONEncoder = {
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.sortedKeys]
    return encoder
  }()

  public static let decoder = JSONDecoder()
}

/// Creates an isolated `UserDefaults` suite for a single test.
/// Each call returns a unique, pre-cleaned suite so parallel tests don't interfere.
public enum TestDefaults {
  public static func makeSuite() -> UserDefaults {
    makeNamedSuite().suite
  }

  /// Same isolated suite, with the domain name kept so tests can snapshot the
  /// exact persistent domain instead of the merged search list.
  public static func makeNamedSuite() -> (name: String, suite: UserDefaults) {
    let name = "com.holeberry.tests.\(UUID().uuidString)"
    guard let suite = UserDefaults(suiteName: name) else {
      fatalError("Failed to create test UserDefaults suite")
    }
    return (name, suite)
  }
}

/// Creates the production connection store over an isolated defaults suite and
/// a mock Keychain, so behavioral tests exercise persistence end to end without
/// touching real storage.
@MainActor
public func makeTestConnectionStore(
  sharedData: UserDefaults = TestDefaults.makeSuite(),
  keychain: MockKeychainManager = MockKeychainManager()
) -> ConcreteConnectionStore {
  ConcreteConnectionStore(serversSuite: sharedData, keychain: keychain)
}

/// Creates the production temporary-unblock store over an isolated defaults
/// suite.
@MainActor
public func makeTestTempUnblockStore(suite: UserDefaults) -> ConcreteTempUnblockStore {
  ConcreteTempUnblockStore(suite: suite)
}

/// Awaits until `condition` returns true, yielding the main actor between checks.
/// Turn-based, not wall-clock: all test work is serialized on the main actor, so
/// pending sink/`Task` work runs while this yields. `maxTurns` is a safety valve
/// against an infinite loop, not a timing dependency.
@MainActor
public func waitUntil(
  maxTurns: Int = 10_000,
  _ condition: @MainActor () -> Bool
) async {
  for _ in 0..<maxTurns {
    if condition() { return }
    await Task.yield()
  }
  Issue.record("waitUntil: condition not met after \(maxTurns) yields")
}

/// Yields enough main-actor turns for any pending sink-emitted work to run.
/// Used for absence assertions (e.g. "no poll was triggered").
@MainActor
public func settle(turns: Int = 100) async {
  for _ in 0..<turns {
    await Task.yield()
  }
}

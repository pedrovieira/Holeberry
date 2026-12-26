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

/// Hands out `UserDefaults` suite names that live under a per-process temporary
/// folder, so test runs never write plists into `~/Library/Preferences`.
///
/// `UserDefaults(suiteName:)` treats an absolute path as the file location, so
/// the plist lands inside `<temporary directory>/holeberry-tests-<pid>`.
/// The folder is removed on normal process exit, and a sweep on first use
/// removes folders left behind by processes that crashed.
public enum TestDefaultsLocation {
  /// Returns a fresh suite name under this process's run folder.
  public static func suiteName(prefix: String) -> String {
    RunFolder.shared.suiteName(prefix: prefix)
  }
}

private func removeRunFolderAtExit() {
  RunFolder.shared.finish()
}

private final class RunFolder: @unchecked Sendable {
  static let shared = RunFolder()

  private static let folderPrefix = "holeberry-tests-"

  private let folder: URL
  private let lock = NSLock()
  private var isPrepared = false
  private var suiteNames: [String] = []

  private init() {
    let base = URL(fileURLWithPath: NSTemporaryDirectory(), isDirectory: true)
    folder = base.appendingPathComponent("\(Self.folderPrefix)\(ProcessInfo.processInfo.processIdentifier)")
    atexit(removeRunFolderAtExit)
  }

  func suiteName(prefix: String) -> String {
    lock.withLock {
      prepareIfNeeded()
      let name = folder.appendingPathComponent("\(prefix).\(UUID().uuidString)").path
      suiteNames.append(name)
      return name
    }
  }

  func finish() {
    let names = lock.withLock { suiteNames }
    for name in names {
      UserDefaults(suiteName: name)?.removePersistentDomain(forName: name)
    }
    try? FileManager.default.removeItem(at: folder)
  }

  private func prepareIfNeeded() {
    guard !isPrepared else { return }
    isPrepared = true
    sweepDeadRuns()
    try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
  }

  /// Removes sibling run folders whose process is gone. A live process may be
  /// running tests from another worktree, so it keeps its folder.
  private func sweepDeadRuns() {
    let base = folder.deletingLastPathComponent()
    guard
      let entries = try? FileManager.default.contentsOfDirectory(
        at: base,
        includingPropertiesForKeys: nil
      )
    else { return }
    let ownPID = ProcessInfo.processInfo.processIdentifier
    for entry in entries {
      let name = entry.lastPathComponent
      guard name.hasPrefix(Self.folderPrefix) else { continue }
      guard let pid = Int32(name.dropFirst(Self.folderPrefix.count)) else { continue }
      guard pid != ownPID else { continue }
      guard kill(pid, 0) == -1, errno == ESRCH else { continue }
      try? FileManager.default.removeItem(at: entry)
    }
  }
}

/// Creates an isolated `UserDefaults` suite for a single test.
/// Each call returns a unique suite so parallel tests don't interfere.
public enum TestDefaults {
  public static func makeSuite() -> UserDefaults {
    makeNamedSuite().suite
  }

  /// Same isolated suite, with the domain name kept so tests can snapshot the
  /// exact persistent domain instead of the merged search list. The suite is
  /// in memory, so tests do not depend on the preferences daemon.
  public static func makeNamedSuite() -> (name: String, suite: UserDefaults) {
    let name = "com.holeberry.tests.\(UUID().uuidString)"
    guard let suite = InMemoryUserDefaults(suiteName: name) else {
      fatalError("Failed to create in-memory test UserDefaults suite")
    }
    return (name, suite)
  }

  /// File-backed suite for tests that need the real system behavior, such as
  /// the volatile argument domain.
  public static func makeFileBackedNamedSuite() -> (name: String, suite: UserDefaults) {
    let name = TestDefaultsLocation.suiteName(prefix: "com.holeberry.tests")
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

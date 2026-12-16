import Foundation
import HoleberryCoreTestSupport
import Testing

@testable import HoleberryCore

@Suite("Gecko profile lock lookup")
struct GeckoProfileLockTests {
  // MARK: - profileFromLockPaths

  @Test("an updater lock is ignored when a profile lock is open")
  func updaterLockIgnored() throws {
    let home = try makeHome()
    defer { try? FileManager.default.removeItem(at: home) }

    let profile = try makeProfileDirectory(
      in: supportDir(home: home), relativePath: "Profiles/locked.default")
    let updater = updaterDirectory(home: home)
    try writePrefsJS(in: updater)

    let resolved = GeckoSessionStoreUrlFetchingStrategy.profileFromLockPaths(
      [lockPath(updater), lockPath(profile)],
      supportDir: supportDir(home: home),
      homeDirectory: home
    )

    #expect(resolved?.standardizedFileURL.path == profile.standardizedFileURL.path)
  }

  @Test("an updater lock alone resolves nothing")
  func updaterLockAloneIgnored() throws {
    let home = try makeHome()
    defer { try? FileManager.default.removeItem(at: home) }

    let updater = updaterDirectory(home: home)
    try writePrefsJS(in: updater)

    let resolved = GeckoSessionStoreUrlFetchingStrategy.profileFromLockPaths(
      [lockPath(updater)],
      supportDir: supportDir(home: home),
      homeDirectory: home
    )

    #expect(resolved == nil)
  }

  @Test("a lock whose directory has no prefs.js resolves nothing")
  func lockWithoutPrefsJS() throws {
    let home = try makeHome()
    defer { try? FileManager.default.removeItem(at: home) }

    let directory = supportDir(home: home).appendingPathComponent("Profiles/empty.default")
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)

    let resolved = GeckoSessionStoreUrlFetchingStrategy.profileFromLockPaths(
      [lockPath(directory)],
      supportDir: supportDir(home: home),
      homeDirectory: home
    )

    #expect(resolved == nil)
  }

  @Test("parent.lock is accepted as a profile lock")
  func parentLockNameAccepted() throws {
    let home = try makeHome()
    defer { try? FileManager.default.removeItem(at: home) }

    let profile = try makeProfileDirectory(
      in: supportDir(home: home), relativePath: "Profiles/older.default")

    let resolved = GeckoSessionStoreUrlFetchingStrategy.profileFromLockPaths(
      [lockPath(profile, name: "parent.lock")],
      supportDir: supportDir(home: home),
      homeDirectory: home
    )

    #expect(resolved?.standardizedFileURL.path == profile.standardizedFileURL.path)
  }

  @Test("unrelated open files are ignored")
  func unrelatedOpenFilesIgnored() throws {
    let home = try makeHome()
    defer { try? FileManager.default.removeItem(at: home) }

    let profile = try makeProfileDirectory(
      in: supportDir(home: home), relativePath: "Profiles/locked.default")
    let paths = [
      "/tmp/holeberry-unrelated",
      profile.appendingPathComponent("prefs.js").path,
      lockPath(profile)
    ]

    let resolved = GeckoSessionStoreUrlFetchingStrategy.profileFromLockPaths(
      paths,
      supportDir: supportDir(home: home),
      homeDirectory: home
    )

    #expect(resolved?.standardizedFileURL.path == profile.standardizedFileURL.path)
  }

  @Test("a name that only contains parentlock is ignored")
  func similarNameIgnored() throws {
    let home = try makeHome()
    defer { try? FileManager.default.removeItem(at: home) }

    let profile = try makeProfileDirectory(
      in: supportDir(home: home), relativePath: "Profiles/locked.default")

    let resolved = GeckoSessionStoreUrlFetchingStrategy.profileFromLockPaths(
      [lockPath(profile, name: "x.parentlock.bak")],
      supportDir: supportDir(home: home),
      homeDirectory: home
    )

    #expect(resolved == nil)
  }

  @Test("a lock under the support directory wins over the first lock")
  func supportDirectoryLockWins() throws {
    let home = try makeHome()
    defer { try? FileManager.default.removeItem(at: home) }

    let custom = try makeProfileDirectory(
      in: home.appendingPathComponent("Elsewhere"), relativePath: "custom.default")
    let profile = try makeProfileDirectory(
      in: supportDir(home: home), relativePath: "Profiles/locked.default")

    let resolved = GeckoSessionStoreUrlFetchingStrategy.profileFromLockPaths(
      [lockPath(custom), lockPath(profile)],
      supportDir: supportDir(home: home),
      homeDirectory: home
    )
    let reversed = GeckoSessionStoreUrlFetchingStrategy.profileFromLockPaths(
      [lockPath(profile), lockPath(custom)],
      supportDir: supportDir(home: home),
      homeDirectory: home
    )

    #expect(resolved?.standardizedFileURL.path == profile.standardizedFileURL.path)
    #expect(reversed?.standardizedFileURL.path == profile.standardizedFileURL.path)
  }

  @Test("without a support-directory lock the first lock wins")
  func firstLockWinsWhenNoneUnderSupportDirectory() throws {
    let home = try makeHome()
    defer { try? FileManager.default.removeItem(at: home) }

    let base = home.appendingPathComponent("Elsewhere")
    let first = try makeProfileDirectory(in: base, relativePath: "first.default")
    let second = try makeProfileDirectory(in: base, relativePath: "second.default")

    let resolved = GeckoSessionStoreUrlFetchingStrategy.profileFromLockPaths(
      [lockPath(first), lockPath(second)],
      supportDir: supportDir(home: home),
      homeDirectory: home
    )

    #expect(resolved?.standardizedFileURL.path == first.standardizedFileURL.path)
  }

  // MARK: - getCurrentURL with a tracked process

  @Test("the factory forwards the process and open-file lister to the Gecko strategy")
  func factoryForwardsProcessAndLister() throws {
    let home = try makeHome()
    defer { try? FileManager.default.removeItem(at: home) }

    let profile = try makeProfileDirectory(
      in: home.appendingPathComponent("Elsewhere"), relativePath: "forwarded.default")
    try writeSession(url: "https://forwarded.example/", in: profile)

    let lister = MockProcessOpenFileLister()
    lister.openFilePathsStub = .success([lockPath(profile)])
    let factory = BrowserActiveUrlFetchingStrategyFactory(
      permissionChecker: AutomationPermissionChecker(),
      scriptExecutor: LiveAppleScriptExecutor(),
      openFileLister: lister
    )

    let url = factory.strategy(for: .fixture(.firefox, pid: 200)).getCurrentURL()

    #expect(url == URL(string: "https://forwarded.example/"))
    #expect(lister.openFilePathsLastArgs == 200)
    #expect(lister.openFilePathsCallCount == 1)
  }

  @Test("the locked profile wins over the profiles.ini default")
  func lockedProfileWinsOverProfilesINI() throws {
    let home = try makeHome()
    defer { try? FileManager.default.removeItem(at: home) }

    let defaultProfile = try makeProfileDirectory(
      in: supportDir(home: home), relativePath: "Profiles/default.default")
    try writeSession(url: "https://default.example/", in: defaultProfile)
    try writeProfilesINI(home: home, defaultProfilePath: "Profiles/default.default")

    let lockedProfile = try makeProfileDirectory(
      in: supportDir(home: home), relativePath: "Profiles/locked.default")
    try writeSession(url: "https://locked.example/", in: lockedProfile)

    let lister = MockProcessOpenFileLister()
    lister.openFilePathsStub = .success([lockPath(lockedProfile)])
    let strategy = makeStrategy(home: home, lister: lister, process: .fixture(.firefox))

    #expect(strategy.getCurrentURL() == URL(string: "https://locked.example/"))
    #expect(lister.openFilePathsLastArgs == 100)
  }

  @Test("a failing file listing falls back to the profiles.ini default")
  func failingListingFallsBackToProfilesINI() throws {
    let home = try makeHome()
    defer { try? FileManager.default.removeItem(at: home) }

    let defaultProfile = try makeProfileDirectory(
      in: supportDir(home: home), relativePath: "Profiles/default.default")
    try writeSession(url: "https://default.example/", in: defaultProfile)
    try writeProfilesINI(home: home, defaultProfilePath: "Profiles/default.default")

    let lister = MockProcessOpenFileLister()
    lister.openFilePathsStub = .failure(POSIXError(.EPERM))
    let strategy = makeStrategy(home: home, lister: lister, process: .fixture(.firefox))

    #expect(strategy.getCurrentURL() == URL(string: "https://default.example/"))
    #expect(lister.openFilePathsCallCount == 1)
  }

  @Test("an empty open-file listing falls back to the profiles.ini default")
  func emptyListingFallsBackToProfilesINI() throws {
    let home = try makeHome()
    defer { try? FileManager.default.removeItem(at: home) }

    let defaultProfile = try makeProfileDirectory(
      in: supportDir(home: home), relativePath: "Profiles/default.default")
    try writeSession(url: "https://default.example/", in: defaultProfile)
    try writeProfilesINI(home: home, defaultProfilePath: "Profiles/default.default")

    let lister = MockProcessOpenFileLister()
    lister.openFilePathsStub = .success([])
    let strategy = makeStrategy(home: home, lister: lister, process: .fixture(.firefox))

    #expect(strategy.getCurrentURL() == URL(string: "https://default.example/"))
    #expect(lister.openFilePathsCallCount == 1)
  }

  @Test("an updater lock alone falls back to the profiles.ini default")
  func updaterLockOnlyFallsBackToProfilesINI() throws {
    let home = try makeHome()
    defer { try? FileManager.default.removeItem(at: home) }

    let defaultProfile = try makeProfileDirectory(
      in: supportDir(home: home), relativePath: "Profiles/default.default")
    try writeSession(url: "https://default.example/", in: defaultProfile)
    try writeProfilesINI(home: home, defaultProfilePath: "Profiles/default.default")

    let updater = updaterDirectory(home: home)
    try writePrefsJS(in: updater)

    let lister = MockProcessOpenFileLister()
    lister.openFilePathsStub = .success([lockPath(updater)])
    let strategy = makeStrategy(home: home, lister: lister, process: .fixture(.firefox))

    #expect(strategy.getCurrentURL() == URL(string: "https://default.example/"))
    #expect(lister.openFilePathsCallCount == 1)
  }

  @Test("two processes of one browser read their own profiles")
  func twoProcessesReadTheirOwnProfiles() throws {
    let home = try makeHome()
    defer { try? FileManager.default.removeItem(at: home) }

    let firstProfile = try makeProfileDirectory(
      in: supportDir(home: home), relativePath: "Profiles/first.default")
    try writeSession(url: "https://first.example/", in: firstProfile)
    let secondProfile = try makeProfileDirectory(
      in: supportDir(home: home), relativePath: "Profiles/second.default")
    try writeSession(url: "https://second.example/", in: secondProfile)
    try writeProfilesINI(home: home, defaultProfilePath: "Profiles/first.default")

    let lister = MockProcessOpenFileLister()
    lister.openFilePathsHandler = { processIdentifier in
      processIdentifier == 100 ? [self.lockPath(firstProfile)] : [self.lockPath(secondProfile)]
    }

    let firstStrategy = makeStrategy(home: home, lister: lister, process: .fixture(.firefox, pid: 100))
    let secondStrategy = makeStrategy(home: home, lister: lister, process: .fixture(.firefox, pid: 200))

    #expect(firstStrategy.getCurrentURL() == URL(string: "https://first.example/"))
    #expect(secondStrategy.getCurrentURL() == URL(string: "https://second.example/"))
  }

  @Test("no tracked process means no file listing")
  func noProcessSkipsListing() throws {
    let home = try makeHome()
    defer { try? FileManager.default.removeItem(at: home) }

    let defaultProfile = try makeProfileDirectory(
      in: supportDir(home: home), relativePath: "Profiles/default.default")
    try writeSession(url: "https://default.example/", in: defaultProfile)
    try writeProfilesINI(home: home, defaultProfilePath: "Profiles/default.default")

    let lister = MockProcessOpenFileLister()
    let strategy = makeStrategy(home: home, lister: lister, process: nil)

    #expect(strategy.getCurrentURL() == URL(string: "https://default.example/"))
    #expect(lister.openFilePathsCallCount == 0)
  }

  // MARK: - Session file freshness

  @Test("a session file older than the browser launch is skipped")
  func staleSessionFileSkipped() throws {
    let home = try makeHome()
    defer { try? FileManager.default.removeItem(at: home) }

    let launchDate = Date(timeIntervalSince1970: 1_700_000_000)
    let profile = try makeProfileDirectory(
      in: supportDir(home: home), relativePath: "Profiles/default.default")
    try writeSession(url: "https://stale.example/", in: profile)
    try writeProfilesINI(home: home, defaultProfilePath: "Profiles/default.default")
    try setModificationDate(launchDate.addingTimeInterval(-3600), of: sessionFileURL(in: profile))

    let lister = MockProcessOpenFileLister()
    lister.openFilePathsStub = .success([lockPath(profile)])
    let strategy = makeStrategy(
      home: home,
      lister: lister,
      process: .fixture(.firefox, launchDate: launchDate)
    )

    #expect(strategy.getCurrentURL() == nil)
  }

  @Test("a session file newer than the browser launch is read")
  func freshSessionFileRead() throws {
    let home = try makeHome()
    defer { try? FileManager.default.removeItem(at: home) }

    let launchDate = Date(timeIntervalSince1970: 1_700_000_000)
    let profile = try makeProfileDirectory(
      in: supportDir(home: home), relativePath: "Profiles/default.default")
    try writeSession(url: "https://fresh.example/", in: profile)
    try writeProfilesINI(home: home, defaultProfilePath: "Profiles/default.default")
    try setModificationDate(launchDate.addingTimeInterval(60), of: sessionFileURL(in: profile))

    let lister = MockProcessOpenFileLister()
    lister.openFilePathsStub = .success([lockPath(profile)])
    let strategy = makeStrategy(
      home: home,
      lister: lister,
      process: .fixture(.firefox, launchDate: launchDate)
    )

    #expect(strategy.getCurrentURL() == URL(string: "https://fresh.example/"))
  }

  @Test("a stale live file falls through to a fresh backup")
  func staleLiveFileFallsThroughToFreshBackup() throws {
    let home = try makeHome()
    defer { try? FileManager.default.removeItem(at: home) }

    let launchDate = Date(timeIntervalSince1970: 1_700_000_000)
    let profile = try makeProfileDirectory(
      in: supportDir(home: home), relativePath: "Profiles/default.default")
    try writeSession(url: "https://stale.example/", in: profile)
    try writeBackupSession(url: "https://backup.example/", in: profile)
    try writeProfilesINI(home: home, defaultProfilePath: "Profiles/default.default")
    try setModificationDate(launchDate.addingTimeInterval(-3600), of: sessionFileURL(in: profile))
    try setModificationDate(launchDate.addingTimeInterval(60), of: backupSessionFileURL(in: profile))

    let lister = MockProcessOpenFileLister()
    lister.openFilePathsStub = .success([lockPath(profile)])
    let strategy = makeStrategy(
      home: home,
      lister: lister,
      process: .fixture(.firefox, launchDate: launchDate)
    )

    #expect(strategy.getCurrentURL() == URL(string: "https://backup.example/"))
  }

  @Test("stale live and backup files return nil")
  func bothFilesStaleReturnNil() throws {
    let home = try makeHome()
    defer { try? FileManager.default.removeItem(at: home) }

    let launchDate = Date(timeIntervalSince1970: 1_700_000_000)
    let profile = try makeProfileDirectory(
      in: supportDir(home: home), relativePath: "Profiles/default.default")
    try writeSession(url: "https://stale-live.example/", in: profile)
    try writeBackupSession(url: "https://stale-backup.example/", in: profile)
    try writeProfilesINI(home: home, defaultProfilePath: "Profiles/default.default")
    try setModificationDate(launchDate.addingTimeInterval(-3600), of: sessionFileURL(in: profile))
    try setModificationDate(launchDate.addingTimeInterval(-1800), of: backupSessionFileURL(in: profile))

    let lister = MockProcessOpenFileLister()
    lister.openFilePathsStub = .success([lockPath(profile)])
    let strategy = makeStrategy(
      home: home,
      lister: lister,
      process: .fixture(.firefox, launchDate: launchDate)
    )

    #expect(strategy.getCurrentURL() == nil)
  }

  @Test("a missing live file and a stale backup return nil")
  func missingLiveFileAndStaleBackupReturnNil() throws {
    let home = try makeHome()
    defer { try? FileManager.default.removeItem(at: home) }

    let launchDate = Date(timeIntervalSince1970: 1_700_000_000)
    let profile = try makeProfileDirectory(
      in: supportDir(home: home), relativePath: "Profiles/default.default")
    try writeBackupSession(url: "https://stale-backup.example/", in: profile)
    try writeProfilesINI(home: home, defaultProfilePath: "Profiles/default.default")
    try setModificationDate(launchDate.addingTimeInterval(-3600), of: backupSessionFileURL(in: profile))

    let lister = MockProcessOpenFileLister()
    lister.openFilePathsStub = .success([lockPath(profile)])
    let strategy = makeStrategy(
      home: home,
      lister: lister,
      process: .fixture(.firefox, launchDate: launchDate)
    )

    #expect(strategy.getCurrentURL() == nil)
  }

  @Test("a live file modified at the launch date is read")
  func liveFileModifiedAtLaunchDateIsRead() throws {
    let home = try makeHome()
    defer { try? FileManager.default.removeItem(at: home) }

    let launchDate = Date(timeIntervalSince1970: 1_700_000_000)
    let profile = try makeProfileDirectory(
      in: supportDir(home: home), relativePath: "Profiles/default.default")
    try writeSession(url: "https://equal.example/", in: profile)
    try writeProfilesINI(home: home, defaultProfilePath: "Profiles/default.default")
    try setModificationDate(launchDate, of: sessionFileURL(in: profile))

    let lister = MockProcessOpenFileLister()
    lister.openFilePathsStub = .success([lockPath(profile)])
    let strategy = makeStrategy(
      home: home,
      lister: lister,
      process: .fixture(.firefox, launchDate: launchDate)
    )

    #expect(strategy.getCurrentURL() == URL(string: "https://equal.example/"))
  }

  @Test("an unknown launch date skips the age check")
  func unknownLaunchDateSkipsAgeCheck() throws {
    let home = try makeHome()
    defer { try? FileManager.default.removeItem(at: home) }

    let profile = try makeProfileDirectory(
      in: supportDir(home: home), relativePath: "Profiles/default.default")
    try writeSession(url: "https://undated.example/", in: profile)
    try writeProfilesINI(home: home, defaultProfilePath: "Profiles/default.default")
    try setModificationDate(Date(timeIntervalSince1970: 1_000), of: sessionFileURL(in: profile))

    let lister = MockProcessOpenFileLister()
    lister.openFilePathsStub = .success([lockPath(profile)])
    let strategy = makeStrategy(home: home, lister: lister, process: .fixture(.firefox))

    #expect(strategy.getCurrentURL() == URL(string: "https://undated.example/"))
  }

  // MARK: - Helpers

  private func makeHome() throws -> URL {
    let home = FileManager.default.temporaryDirectory
      .appendingPathComponent("HoleberryGeckoLock-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
    return home
  }

  private func supportDir(home: URL) -> URL {
    home.appendingPathComponent("Library/Application Support/Firefox")
  }

  private func updaterDirectory(home: URL) -> URL {
    home.appendingPathComponent("Library/Caches/Mozilla/updates/Applications/Firefox")
  }

  @discardableResult
  private func makeProfileDirectory(in base: URL, relativePath: String) throws -> URL {
    let directory = base.appendingPathComponent(relativePath)
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    try writePrefsJS(in: directory)
    return directory
  }

  private func writePrefsJS(in directory: URL) throws {
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    try Data("pref".utf8).write(to: directory.appendingPathComponent("prefs.js"))
  }

  private func lockPath(_ directory: URL, name: String = ".parentlock") -> String {
    directory.appendingPathComponent(name).path
  }

  private func writeProfilesINI(home: URL, defaultProfilePath: String) throws {
    let ini = """
      [Profile0]
      Name=default
      IsRelative=1
      Path=\(defaultProfilePath)
      Default=1
      """
    try Data(ini.utf8).write(to: supportDir(home: home).appendingPathComponent("profiles.ini"))
  }

  private func sessionFileURL(in profile: URL) -> URL {
    profile.appendingPathComponent("sessionstore-backups/recovery.jsonlz4")
  }

  private func backupSessionFileURL(in profile: URL) -> URL {
    profile.appendingPathComponent("sessionstore-backups/recovery.baklz4")
  }

  private func writeSession(url: String, in profile: URL) throws {
    try writeSessionFile(url: url, to: sessionFileURL(in: profile))
  }

  private func writeBackupSession(url: String, in profile: URL) throws {
    try writeSessionFile(url: url, to: backupSessionFileURL(in: profile))
  }

  private func writeSessionFile(url: String, to fileURL: URL) throws {
    let json = GeckoSessionFixtures.sessionJSON(windowURLs: [url], selectedWindow: 1)
    try FileManager.default.createDirectory(
      at: fileURL.deletingLastPathComponent(), withIntermediateDirectories: true)
    try GeckoSessionFixtures.mozLz4(json).write(to: fileURL)
  }

  private func setModificationDate(_ date: Date, of fileURL: URL) throws {
    try FileManager.default.setAttributes([.modificationDate: date], ofItemAtPath: fileURL.path)
  }

  private func makeStrategy(
    home: URL,
    lister: MockProcessOpenFileLister,
    process: BrowserProcess?
  ) -> GeckoSessionStoreUrlFetchingStrategy {
    GeckoSessionStoreUrlFetchingStrategy(
      browser: .firefox,
      supportDirName: "Firefox",
      category: "test",
      homeDirectory: home,
      process: process,
      openFileLister: lister
    )
  }
}

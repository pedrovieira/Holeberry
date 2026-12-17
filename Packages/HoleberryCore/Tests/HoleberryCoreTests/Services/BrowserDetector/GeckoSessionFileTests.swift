import Foundation
import HoleberryCoreTestSupport
import Testing

@testable import HoleberryCore

@Suite("Gecko session file selection")
struct GeckoSessionFileTests {
  @Test("Pale Moon layout reads a plain JSON sessionstore.js")
  func paleMoonReadsPlainJSONSessionFile() throws {
    let json = GeckoSessionFixtures.sessionJSON(windowURLs: ["https://pale.example/x"], selectedWindow: 1)
    let home = try makeProfile(supportDirName: "Pale Moon", files: ["sessionstore.js": json])
    defer { try? FileManager.default.removeItem(at: home) }
    let strategy = GeckoSessionStoreUrlFetchingStrategy(
      browser: .firefox,
      supportDirName: "Pale Moon",
      category: "test",
      sessionStoreFiles: ["sessionstore.js"],
      homeDirectory: home,
      process: nil,
      openFileLister: MockProcessOpenFileLister()
    )
    #expect(strategy.getCurrentURL() == URL(string: "https://pale.example/x"))
  }

  @Test("the first readable file in the list wins")
  func firstReadableFileWins() throws {
    let firstSession = GeckoSessionFixtures.sessionJSON(windowURLs: ["https://a.example/"], selectedWindow: 1)
    let secondSession = GeckoSessionFixtures.sessionJSON(windowURLs: ["https://b.example/"], selectedWindow: 1)
    let home = try makeProfile(supportDirName: "Firefox", files: ["a.json": firstSession, "b.json": secondSession])
    defer { try? FileManager.default.removeItem(at: home) }
    let strategy = GeckoSessionStoreUrlFetchingStrategy(
      browser: .firefox,
      supportDirName: "Firefox",
      category: "test",
      sessionStoreFiles: ["a.json", "b.json"],
      homeDirectory: home,
      process: nil,
      openFileLister: MockProcessOpenFileLister()
    )
    #expect(strategy.getCurrentURL() == URL(string: "https://a.example/"))
  }

  @Test("a later file is used when earlier files are missing")
  func laterFileUsedWhenEarlierMissing() throws {
    let secondSession = GeckoSessionFixtures.sessionJSON(windowURLs: ["https://b.example/"], selectedWindow: 1)
    let home = try makeProfile(supportDirName: "Firefox", files: ["b.json": secondSession])
    defer { try? FileManager.default.removeItem(at: home) }
    let strategy = GeckoSessionStoreUrlFetchingStrategy(
      browser: .firefox,
      supportDirName: "Firefox",
      category: "test",
      sessionStoreFiles: ["a.json", "b.json"],
      homeDirectory: home,
      process: nil,
      openFileLister: MockProcessOpenFileLister()
    )
    #expect(strategy.getCurrentURL() == URL(string: "https://b.example/"))
  }

  @Test("default files read Firefox's recovery.jsonlz4")
  func defaultFilesReadFirefoxRecoveryFile() throws {
    let json = GeckoSessionFixtures.sessionJSON(windowURLs: ["https://fx.example/"], selectedWindow: 1)
    let home = try makeProfile(
      supportDirName: "Firefox",
      files: ["sessionstore-backups/recovery.jsonlz4": GeckoSessionFixtures.mozLz4(json)]
    )
    defer { try? FileManager.default.removeItem(at: home) }
    let strategy = GeckoSessionStoreUrlFetchingStrategy(
      browser: .firefox,
      supportDirName: "Firefox",
      category: "test",
      homeDirectory: home,
      process: nil,
      openFileLister: MockProcessOpenFileLister()
    )
    #expect(strategy.getCurrentURL() == URL(string: "https://fx.example/"))
  }

  @Test("no listed file present returns nil")
  func noListedFileReturnsNil() throws {
    let home = try makeProfile(supportDirName: "Firefox", files: [:])
    defer { try? FileManager.default.removeItem(at: home) }
    let strategy = GeckoSessionStoreUrlFetchingStrategy(
      browser: .firefox,
      supportDirName: "Firefox",
      category: "test",
      sessionStoreFiles: ["sessionstore.json"],
      homeDirectory: home,
      process: nil,
      openFileLister: MockProcessOpenFileLister()
    )
    #expect(strategy.getCurrentURL() == nil)
  }

  @Test("an undecodable recovery file falls through to recovery.baklz4")
  func undecodableRecoveryFallsThroughToBackup() throws {
    let json = GeckoSessionFixtures.sessionJSON(windowURLs: ["https://backup.example/"], selectedWindow: 1)
    let home = try makeProfile(
      supportDirName: "Firefox",
      files: [
        "sessionstore-backups/recovery.jsonlz4": Data("garbage".utf8),
        "sessionstore-backups/recovery.baklz4": GeckoSessionFixtures.mozLz4(json)
      ]
    )
    defer { try? FileManager.default.removeItem(at: home) }
    let strategy = GeckoSessionStoreUrlFetchingStrategy(
      browser: .firefox,
      supportDirName: "Firefox",
      category: "test",
      homeDirectory: home,
      process: nil,
      openFileLister: MockProcessOpenFileLister()
    )
    #expect(strategy.getCurrentURL() == URL(string: "https://backup.example/"))
  }

  @Test("a huge declared size in recovery.jsonlz4 falls through to recovery.baklz4")
  func hugeDeclaredSizeFallsThroughToBackup() throws {
    let json = GeckoSessionFixtures.sessionJSON(windowURLs: ["https://backup.example/"], selectedWindow: 1)
    var hugeHeader = Data("mozLz40\0".utf8)
    hugeHeader.append(contentsOf: [0xff, 0xff, 0xff, 0xff, 0x01, 0x02, 0x03])
    let home = try makeProfile(
      supportDirName: "Firefox",
      files: [
        "sessionstore-backups/recovery.jsonlz4": hugeHeader,
        "sessionstore-backups/recovery.baklz4": GeckoSessionFixtures.mozLz4(json)
      ]
    )
    defer { try? FileManager.default.removeItem(at: home) }
    let strategy = GeckoSessionStoreUrlFetchingStrategy(
      browser: .firefox,
      supportDirName: "Firefox",
      category: "test",
      homeDirectory: home,
      process: nil,
      openFileLister: MockProcessOpenFileLister()
    )
    #expect(strategy.getCurrentURL() == URL(string: "https://backup.example/"))
  }

  @Test("recovery.baklz4 is read when the live file is absent")
  func backupFileReadWhenLiveFileAbsent() throws {
    let json = GeckoSessionFixtures.sessionJSON(windowURLs: ["https://backup.example/"], selectedWindow: 1)
    let home = try makeProfile(
      supportDirName: "Firefox",
      files: ["sessionstore-backups/recovery.baklz4": GeckoSessionFixtures.mozLz4(json)]
    )
    defer { try? FileManager.default.removeItem(at: home) }
    let strategy = GeckoSessionStoreUrlFetchingStrategy(
      browser: .firefox,
      supportDirName: "Firefox",
      category: "test",
      homeDirectory: home,
      process: nil,
      openFileLister: MockProcessOpenFileLister()
    )
    #expect(strategy.getCurrentURL() == URL(string: "https://backup.example/"))
  }

  @Test("a session with no top window does not fall through to the backup")
  func sessionWithoutTopWindowDoesNotFallThrough() throws {
    let windows = [
      GeckoSessionFixtures.window(urls: ["https://second.example/"], selected: 1, zIndex: 2),
      GeckoSessionFixtures.window(urls: ["https://third.example/"], selected: 1, zIndex: 3)
    ]
    let live = GeckoSessionFixtures.session(windows: windows, selectedWindow: 1)
    let backup = GeckoSessionFixtures.sessionJSON(windowURLs: ["https://backup.example/"], selectedWindow: 1)
    let home = try makeProfile(
      supportDirName: "Firefox",
      files: [
        "sessionstore-backups/recovery.jsonlz4": GeckoSessionFixtures.mozLz4(live),
        "sessionstore-backups/recovery.baklz4": GeckoSessionFixtures.mozLz4(backup)
      ]
    )
    defer { try? FileManager.default.removeItem(at: home) }
    let strategy = GeckoSessionStoreUrlFetchingStrategy(
      browser: .firefox,
      supportDirName: "Firefox",
      category: "test",
      homeDirectory: home,
      process: nil,
      openFileLister: MockProcessOpenFileLister()
    )
    #expect(strategy.getCurrentURL() == nil)
  }

  @Test("an encrypted live file does not fall through to the backup")
  func encryptedLiveFileDoesNotFallThrough() throws {
    var encrypted = GeckoSessionFixtures.encryptedMagic
    encrypted.append(contentsOf: [0x9f, 0x2a, 0x11])
    let backup = GeckoSessionFixtures.sessionJSON(windowURLs: ["https://backup.example/"], selectedWindow: 1)
    let home = try makeProfile(
      supportDirName: "Firefox",
      files: [
        "sessionstore-backups/recovery.jsonlz4": encrypted,
        "sessionstore-backups/recovery.baklz4": GeckoSessionFixtures.mozLz4(backup)
      ]
    )
    defer { try? FileManager.default.removeItem(at: home) }
    let strategy = GeckoSessionStoreUrlFetchingStrategy(
      browser: .firefox,
      supportDirName: "Firefox",
      category: "test",
      homeDirectory: home,
      process: nil,
      openFileLister: MockProcessOpenFileLister()
    )
    #expect(strategy.getCurrentURL() == nil)
  }

  @Test("sessionstore.jsonlz4 is not in the Firefox list")
  func sessionstoreFileIsNotRead() throws {
    let json = GeckoSessionFixtures.sessionJSON(windowURLs: ["https://shutdown.example/"], selectedWindow: 1)
    let home = try makeProfile(
      supportDirName: "Firefox",
      files: ["sessionstore.jsonlz4": GeckoSessionFixtures.mozLz4(json)]
    )
    defer { try? FileManager.default.removeItem(at: home) }
    let strategy = GeckoSessionStoreUrlFetchingStrategy(
      browser: .firefox,
      supportDirName: "Firefox",
      category: "test",
      homeDirectory: home,
      process: nil,
      openFileLister: MockProcessOpenFileLister()
    )
    #expect(strategy.getCurrentURL() == nil)
  }

  // MARK: - Helpers

  private func makeProfile(supportDirName: String, files: [String: Data]) throws -> URL {
    let home = FileManager.default.temporaryDirectory
      .appendingPathComponent("HoleberryGeckoFiles-\(UUID().uuidString)")
    let supportDir = home.appendingPathComponent("Library/Application Support/\(supportDirName)")
    let profile = supportDir.appendingPathComponent("Profiles/test.default")
    try FileManager.default.createDirectory(at: profile, withIntermediateDirectories: true)

    let ini = """
      [Profile0]
      Name=default
      IsRelative=1
      Path=Profiles/test.default
      Default=1
      """
    try Data(ini.utf8).write(to: supportDir.appendingPathComponent("profiles.ini"))

    for (path, data) in files {
      let url = profile.appendingPathComponent(path)
      try FileManager.default.createDirectory(
        at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
      try data.write(to: url)
    }
    return home
  }
}

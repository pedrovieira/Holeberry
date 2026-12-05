import Foundation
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
      homeDirectory: home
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
      homeDirectory: home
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
      homeDirectory: home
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
      homeDirectory: home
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
      homeDirectory: home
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

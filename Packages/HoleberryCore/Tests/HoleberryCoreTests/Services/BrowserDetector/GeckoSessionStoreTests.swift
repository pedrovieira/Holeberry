import Foundation
import Testing

@testable import HoleberryCore

// MARK: - GeckoSessionStoreUrlFetchingStrategy - profiles.ini parsing

@Suite("GeckoSessionStore URL fetching")
struct GeckoSessionStoreTests {
  private let supportDir = URL(fileURLWithPath: "/Users/test/Library/Application Support/Firefox")

  // MARK: - profiles.ini: Install section

  @Test("resolves Install section with Locked=1")
  func installSectionLocked() {
    let ini = """
      [Install404C0A7C0A7C404C]
      Default=profiles.ini
      Locked=1
      """
    let path = GeckoSessionStoreUrlFetchingStrategy.resolveProfileFromInstallSection(in: ini, supportDir: supportDir)
    #expect(path != nil)
    #expect(path?.path == "/Users/test/Library/Application Support/Firefox/profiles.ini")
  }

  @Test("ignores Install section without Locked=1")
  func installSectionNotLocked() {
    let ini = """
      [Install404C0A7C0A7C404C]
      Default=profiles.ini
      Locked=0
      """
    let path = GeckoSessionStoreUrlFetchingStrategy.resolveProfileFromInstallSection(in: ini, supportDir: supportDir)
    #expect(path == nil)
  }

  @Test("ignores non-Install sections while scanning")
  func installSectionSkipsNonInstall() {
    let ini = """
      [General]
      StartWithLastProfile=1
      [Install404C0A7C0A7C404C]
      Default=test-profile
      Locked=1
      """
    let path = GeckoSessionStoreUrlFetchingStrategy.resolveProfileFromInstallSection(in: ini, supportDir: supportDir)
    #expect(path?.path == "/Users/test/Library/Application Support/Firefox/test-profile")
  }

  @Test("rejects Install default with traversal path")
  func installSectionRejectsTraversal() {
    let ini = """
      [Install404C0A7C0A7C404C]
      Default=../../../../etc
      Locked=1
      """
    let path = GeckoSessionStoreUrlFetchingStrategy.resolveProfileFromInstallSection(in: ini, supportDir: supportDir)
    #expect(path == nil)
  }

  // MARK: - profiles.ini: Profile section

  @Test("resolves Profile section with Default=1")
  func profileSectionDefault() {
    let ini = """
      [Profile0]
      Name=default
      Path=Profiles/abcdef.default
      Default=1
      IsRelative=1
      """
    let path = GeckoSessionStoreUrlFetchingStrategy.resolveProfileFromProfileSection(in: ini, supportDir: supportDir)
    #expect(path != nil)
    #expect(path?.path == "/Users/test/Library/Application Support/Firefox/Profiles/abcdef.default")
  }

  @Test("skips non-default profiles")
  func profileSectionNonDefault() {
    let ini = """
      [Profile0]
      Name=dev
      Path=Profiles/dev-profile
      Default=0
      IsRelative=1

      [Profile1]
      Name=default
      Path=Profiles/abcdef.default
      Default=1
      IsRelative=1
      """
    let path = GeckoSessionStoreUrlFetchingStrategy.resolveProfileFromProfileSection(in: ini, supportDir: supportDir)
    guard let pathStr = path?.path else {
      Issue.record("Expected non-nil path")
      return
    }
    #expect(pathStr.contains("abcdef.default"))
  }

  @Test("resolves absolute path when IsRelative=0")
  func profileSectionAbsolute() {
    let ini = """
      [Profile0]
      Name=custom
      Path=/Users/custom/Library/Firefox/Profiles/custom
      Default=1
      IsRelative=0
      """
    let path = GeckoSessionStoreUrlFetchingStrategy.resolveProfileFromProfileSection(in: ini, supportDir: supportDir)
    #expect(path != nil)
    #expect(path?.path == "/Users/custom/Library/Firefox/Profiles/custom")
  }

  @Test("rejects default profile with traversal path")
  func profileSectionRejectsTraversal() {
    let ini = """
      [Profile0]
      Name=default
      Path=../../etc
      Default=1
      IsRelative=1
      """
    let path = GeckoSessionStoreUrlFetchingStrategy.resolveProfileFromProfileSection(in: ini, supportDir: supportDir)
    #expect(path == nil)
  }

  @Test("returns nil when no default profile")
  func profileSectionNoDefault() {
    let ini = """
      [Profile0]
      Name=dev
      Path=Profiles/dev
      Default=0
      IsRelative=1
      """
    let path = GeckoSessionStoreUrlFetchingStrategy.resolveProfileFromProfileSection(in: ini, supportDir: supportDir)
    #expect(path == nil)
  }

  @Test("returns nil for empty content")
  func emptyContent() {
    let path = GeckoSessionStoreUrlFetchingStrategy.resolveProfileFromInstallSection(in: "", supportDir: supportDir)
    #expect(path == nil)
  }

  // MARK: - resolvePath

  @Test("resolvePath relative appends to supportDir")
  func resolvePathRelative() {
    let url = GeckoSessionStoreUrlFetchingStrategy.resolvePath(
      "Profiles/test", isRelative: true, supportDir: supportDir)
    #expect(url?.path == "/Users/test/Library/Application Support/Firefox/Profiles/test")
  }

  @Test("resolvePath absolute returns as-is")
  func resolvePathAbsolute() {
    let url = GeckoSessionStoreUrlFetchingStrategy.resolvePath(
      "/custom/path", isRelative: false, supportDir: supportDir)
    #expect(url?.path == "/custom/path")
  }

  @Test("resolvePath rejects path traversal in relative paths")
  func resolvePathRejectsTraversal() {
    let url = GeckoSessionStoreUrlFetchingStrategy.resolvePath(
      "../../../etc", isRelative: true, supportDir: supportDir)
    #expect(url == nil)
  }

  @Test("resolvePath allows redundant dot components")
  func resolvePathAllowsDotComponents() {
    let url = GeckoSessionStoreUrlFetchingStrategy.resolvePath(
      "./Profiles/test", isRelative: true, supportDir: supportDir)
    #expect(url?.path == "/Users/test/Library/Application Support/Firefox/Profiles/test")
  }

  @Test("resolvePath allows parent components that stay in bounds")
  func resolvePathAllowsInBoundsParentComponents() {
    let url = GeckoSessionStoreUrlFetchingStrategy.resolvePath(
      "Profiles/../custom", isRelative: true, supportDir: supportDir)
    #expect(url?.path == "/Users/test/Library/Application Support/Firefox/custom")
  }

  @Test("resolvePath rejects parent components escaping through a subpath")
  func resolvePathRejectsEscapeThroughParentComponents() {
    let url = GeckoSessionStoreUrlFetchingStrategy.resolvePath(
      "Profiles/../../etc", isRelative: true, supportDir: supportDir)
    #expect(url == nil)
  }

  @Test("resolvePath normalizes parent components in absolute paths")
  func resolvePathNormalizesAbsoluteParentComponents() {
    let url = GeckoSessionStoreUrlFetchingStrategy.resolvePath(
      "/Users/test/../../etc", isRelative: false, supportDir: supportDir)
    #expect(url?.path == "/etc")
  }

  @Test("resolvePath rejects relative value when IsRelative=0")
  func resolvePathRejectsNonAbsoluteWhenAbsoluteRequired() {
    let url = GeckoSessionStoreUrlFetchingStrategy.resolvePath(
      "Profiles/test", isRelative: false, supportDir: supportDir)
    #expect(url == nil)
  }

  @Test("resolvePath rejects empty path")
  func resolvePathRejectsEmpty() {
    let url = GeckoSessionStoreUrlFetchingStrategy.resolvePath(
      "", isRelative: true, supportDir: supportDir)
    #expect(url == nil)
  }

  // MARK: - mozLZ4 / extractURL

  @Test("extractURL returns nil for data smaller than header")
  func extractURLTooSmall() {
    let data = Data([0x6d, 0x6f, 0x7a, 0x4c])  // "mozL" only
    let url = GeckoSessionStoreUrlFetchingStrategy.extractURL(from: data)
    #expect(url == nil)
  }

  @Test("a mozLz4 header with a huge declared size returns nil")
  func hugeDeclaredSizeReturnsNil() {
    var data = Data("mozLz40\0".utf8)
    data.append(contentsOf: [0xff, 0xff, 0xff, 0xff, 0x01, 0x02, 0x03])
    #expect(GeckoSessionStoreUrlFetchingStrategy.extractURL(from: data) == nil)
    #expect(GeckoSessionStoreUrlFetchingStrategy.decodeSessionStore(data) == nil)
  }

  @Test("extractURL returns nil for invalid magic bytes")
  func extractURLInvalidMagic() {
    var data = Data(repeating: 0, count: 13)
    data[0] = 0x00  // wrong magic
    let url = GeckoSessionStoreUrlFetchingStrategy.extractURL(from: data)
    #expect(url == nil)
  }

  @Test("extractURL returns nil for corrupted compressed data")
  func extractURLCorrupted() {
    var data = Data("mozLz40\0".utf8)
    // Uncompressed size = 100 bytes (little-endian)
    data.append(contentsOf: [100, 0, 0, 0])
    // Corrupted payload
    data.append(contentsOf: [0x01, 0x02, 0x03])
    let url = GeckoSessionStoreUrlFetchingStrategy.extractURL(from: data)
    #expect(url == nil)
  }

  // MARK: - Plain JSON / selectedWindow

  @Test("extractURL reads a plain JSON session file")
  func extractURLPlainJSON() {
    let data = GeckoSessionFixtures.sessionJSON(
      windowURLs: ["https://one.example/a", "https://two.example/b"], selectedWindow: 2)
    #expect(GeckoSessionStoreUrlFetchingStrategy.extractURL(from: data) == "https://two.example/b")
  }

  @Test("extractURL reads a mozLz4 session file")
  func extractURLMozLz4() {
    let json = GeckoSessionFixtures.sessionJSON(windowURLs: ["https://moz.example/"], selectedWindow: 1)
    let data = GeckoSessionFixtures.mozLz4(json)
    #expect(GeckoSessionStoreUrlFetchingStrategy.extractURL(from: data) == "https://moz.example/")
  }

  @Test("selectedWindow 0 (no active window) falls back to the first window")
  func extractURLSelectedWindowZeroUsesFirstWindow() {
    let data = GeckoSessionFixtures.sessionJSON(
      windowURLs: ["https://first.example/", "https://second.example/"], selectedWindow: 0)
    #expect(GeckoSessionStoreUrlFetchingStrategy.extractURL(from: data) == "https://first.example/")
  }

  @Test("selectedWindow 0 with no windows returns nil")
  func extractURLSelectedWindowZeroNoWindows() {
    let data = GeckoSessionFixtures.sessionJSON(windowURLs: [], selectedWindow: 0)
    #expect(GeckoSessionStoreUrlFetchingStrategy.extractURL(from: data) == nil)
  }

  @Test("selectedWindow past the last window returns nil")
  func extractURLSelectedWindowOutOfRange() {
    let data = GeckoSessionFixtures.sessionJSON(windowURLs: ["https://only.example/"], selectedWindow: 2)
    #expect(GeckoSessionStoreUrlFetchingStrategy.extractURL(from: data) == nil)
  }

  @Test("a truncated plain JSON session file returns nil")
  func extractURLTruncatedPlainJSON() {
    let full = GeckoSessionFixtures.sessionJSON(windowURLs: ["https://cut.example/"], selectedWindow: 1)
    #expect(GeckoSessionStoreUrlFetchingStrategy.extractURL(from: full.prefix(full.count / 2)) == nil)
  }

  @Test("data that is neither mozLz4 nor JSON returns nil")
  func extractURLRejectsNonJSON() {
    #expect(GeckoSessionStoreUrlFetchingStrategy.extractURL(from: Data("not a session".utf8)) == nil)
  }

  // MARK: - zIndex window selection

  @Test("zIndex 1 picks the most recently used window")
  func extractURLZIndexPicksTopWindow() {
    let windows = [
      GeckoSessionFixtures.window(urls: ["https://older.example/"], selected: 1, zIndex: 2),
      GeckoSessionFixtures.window(
        urls: ["https://top-a.example/", "https://top-b.example/"], selected: 2, zIndex: 1),
      GeckoSessionFixtures.window(urls: ["https://oldest.example/"], selected: 1, zIndex: 3)
    ]
    let data = GeckoSessionFixtures.session(windows: windows, selectedWindow: 1)
    #expect(GeckoSessionStoreUrlFetchingStrategy.extractURL(from: data) == "https://top-b.example/")
  }

  @Test("a removed private top window leaves no active window")
  func extractURLNoTopWindowAfterPrivateWindowRemoved() {
    let windows = [
      GeckoSessionFixtures.window(urls: ["https://second.example/"], selected: 1, zIndex: 2),
      GeckoSessionFixtures.window(urls: ["https://third.example/"], selected: 1, zIndex: 3)
    ]
    let data = GeckoSessionFixtures.session(windows: windows, selectedWindow: 1)
    #expect(GeckoSessionStoreUrlFetchingStrategy.extractURL(from: data) == nil)
  }

  @Test("zIndex wins over a zero selectedWindow")
  func extractURLZIndexWithSelectedWindowZero() {
    let windows = [
      GeckoSessionFixtures.window(urls: ["https://old.example/"], selected: 1, zIndex: 2),
      GeckoSessionFixtures.window(urls: ["https://top.example/"], selected: 1, zIndex: 1)
    ]
    let data = GeckoSessionFixtures.session(windows: windows, selectedWindow: 0)
    #expect(GeckoSessionStoreUrlFetchingStrategy.extractURL(from: data) == "https://top.example/")
  }

  @Test("without zIndex the selectedWindow picks the window")
  func extractURLWithoutZIndexUsesSelectedWindow() {
    let windows = [
      GeckoSessionFixtures.window(urls: ["https://first.example/"], selected: 1),
      GeckoSessionFixtures.window(urls: ["https://second-a.example/", "https://second-b.example/"], selected: 2),
      GeckoSessionFixtures.window(urls: ["https://third.example/"], selected: 1)
    ]
    let data = GeckoSessionFixtures.session(windows: windows, selectedWindow: 2)
    #expect(GeckoSessionStoreUrlFetchingStrategy.extractURL(from: data) == "https://second-b.example/")
  }

  @Test("a tab with no history entries returns nil")
  func extractURLTabWithoutEntries() {
    let tab: [String: Any] = ["selected": 1, "index": 1, "entries": []]
    let window: [String: Any] = ["tabs": [tab], "selected": 1]
    let data = GeckoSessionFixtures.session(windows: [window], selectedWindow: 1)
    #expect(GeckoSessionStoreUrlFetchingStrategy.sessionDocument(from: data) != nil)
    #expect(GeckoSessionStoreUrlFetchingStrategy.extractURL(from: data) == nil)
  }

  // MARK: - Encrypted session files

  @Test("an encrypted session file returns nil")
  func extractURLEncryptedFile() {
    var data = GeckoSessionFixtures.encryptedMagic
    data.append(contentsOf: [0x01, 0x02, 0x03])
    #expect(GeckoSessionStoreUrlFetchingStrategy.extractURL(from: data) == nil)
    #expect(GeckoSessionStoreUrlFetchingStrategy.isEncrypted(data))
  }

  @Test("isEncrypted rejects a mozLz4 session file")
  func isEncryptedRejectsMozLz4() {
    let json = GeckoSessionFixtures.sessionJSON(windowURLs: ["https://plain.example/"], selectedWindow: 1)
    let data = GeckoSessionFixtures.mozLz4(json)
    #expect(!GeckoSessionStoreUrlFetchingStrategy.isEncrypted(data))
  }
}

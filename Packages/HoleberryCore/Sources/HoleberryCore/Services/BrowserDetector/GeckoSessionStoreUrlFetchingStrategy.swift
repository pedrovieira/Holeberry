import Foundation
import OSLog

final class GeckoSessionStoreUrlFetchingStrategy: BrowserActiveUrlFetchingStrategy {
  /// The result of probing the browser's support directory.
  enum SupportDirectoryAccess: Equatable {
    case readable
    case denied
    case unavailable
  }

  let browser: Browser
  private let logger: Logger
  private let supportDir: URL
  private let homeDirectory: URL
  private let listDirectory: DirectoryListing
  private let sessionStoreFiles: [String]
  private let process: BrowserProcess?
  private let openFileLister: any ProcessOpenFileListing

  /// Session files in priority order, relative to the profile directory: the live file
  /// first, then the backup kept while the live file is replaced.
  /// `sessionstore.jsonlz4` is not listed: Firefox writes it only at clean shutdown.
  static let firefoxSessionStoreFiles: [String] = [
    "sessionstore-backups/recovery.jsonlz4",
    "sessionstore-backups/recovery.baklz4"
  ]

  /// Directory listing, injected so tests can drive the probe with synthetic errors.
  typealias DirectoryListing = @Sendable (String) throws -> [String]

  init(
    browser: Browser,
    supportDirName: String,
    category: String,
    sessionStoreFiles: [String] = GeckoSessionStoreUrlFetchingStrategy.firefoxSessionStoreFiles,
    homeDirectory: URL = FileManager.default.homeDirectoryForCurrentUser,
    process: BrowserProcess?,
    openFileLister: any ProcessOpenFileListing,
    listDirectory: @escaping DirectoryListing = { try FileManager.default.contentsOfDirectory(atPath: $0) }
  ) {
    self.browser = browser
    self.supportDir = homeDirectory.appendingPathComponent("Library/Application Support/\(supportDirName)")
    self.homeDirectory = homeDirectory
    self.logger = Logger(subsystem: Logger.appSubsystem, category: category)
    self.listDirectory = listDirectory
    self.sessionStoreFiles = sessionStoreFiles
    self.process = process
    self.openFileLister = openFileLister
  }

  func getCurrentURL() -> URL? {
    guard let profilePath = resolveProfilePath() else {
      logger.warning("Could not resolve the browser profile")
      return nil
    }

    // Read the first session file that yields a session document, in the browser's
    // own priority order. A file that parses but has no active tab URL is final:
    // an older file would only report an older URL.
    for relativePath in sessionStoreFiles {
      let fileURL = profilePath.appendingPathComponent(relativePath)
      if let launchDate = process?.launchDate {
        guard let modificationDate = Self.modificationDate(of: fileURL) else {
          logger.notice("Session file \(relativePath, privacy: .public) has no readable modification date")
          continue
        }
        if modificationDate < launchDate {
          logger.notice("Session file \(relativePath, privacy: .public) predates the browser launch")
          continue
        }
      }
      guard let data = try? Data(contentsOf: fileURL) else { continue }
      if Self.isEncrypted(data) {
        logger.notice("Encrypted session file \(relativePath, privacy: .public)")
        return nil
      }
      guard let session = Self.sessionDocument(from: data) else {
        logger.notice("Could not decode session file \(relativePath, privacy: .public)")
        continue
      }
      guard let urlString = Self.activeTabURL(inSession: session),
        let url = URL(string: urlString)
      else {
        logger.notice("Session file \(relativePath, privacy: .public) has no active tab URL")
        return nil
      }
      return url
    }

    logger.warning("No usable session file in \(profilePath.path)")
    return nil
  }

  /// The profile of the tracked process, or the `profiles.ini` default when the
  /// process holds no profile lock.
  private func resolveProfilePath() -> URL? {
    if let process, process.processIdentifier > 0 {
      let processIdentifier = Int(process.processIdentifier)
      do {
        let paths = try openFileLister.openFilePaths(processIdentifier: process.processIdentifier)
        if let locked = Self.profileFromLockPaths(
          paths,
          supportDir: supportDir,
          homeDirectory: homeDirectory
        ) {
          logger.debug("Profile from process lock: \(locked.path)")
          return locked
        }
        logger.notice("No profile lock in the open files of pid \(processIdentifier)")
      } catch {
        logger.notice(
          "Could not read the open files of pid \(processIdentifier): \(error.localizedDescription, privacy: .public)"
        )
      }
    }

    return resolveDefaultProfilePath(from: supportDir.appendingPathComponent("profiles.ini"))
  }

  // MARK: - Permission

  func accessState() -> BrowserAccessState {
    switch checkSupportDirectoryAccess() {
    case .readable:
      return .allowed
    case .denied:
      logger.notice("System denied access to \(self.supportDir.path, privacy: .public)")
      return .denied(.filesAndFolders)
    case .unavailable:
      // Not installed or never launched — treated as "no permission problem".
      return .allowed
    }
  }

  /// Intentionally empty: macOS has no consent dialog for Gecko folder access,
  /// so `accessState()` never reports `.notDetermined` and a denial is only
  /// fixable in System Settings → Files & Folders.
  func requestAccess() async {}

  /// Probes the support directory. macOS 27+ app-data protection fails the read
  /// with `NSFileReadNoPermissionError`.
  private func checkSupportDirectoryAccess() -> SupportDirectoryAccess {
    do {
      _ = try listDirectory(supportDir.path)
      return .readable
    } catch {
      return Self.isPermissionError(error) ? .denied : .unavailable
    }
  }

  /// Whether an error is a POSIX-level permission failure rather than, say,
  /// a missing file. Permission errors come from the OS policy, not from the
  /// browser's own state, so the user can fix them in System Settings.
  private static func isPermissionError(_ error: any Error) -> Bool {
    let nsError = error as NSError
    if nsError.domain == NSCocoaErrorDomain, nsError.code == NSFileReadNoPermissionError {
      return true
    }
    if nsError.domain == NSPOSIXErrorDomain, nsError.code == Int(EPERM) || nsError.code == Int(EACCES) {
      return true
    }
    if let underlying = nsError.userInfo[NSUnderlyingErrorKey] as? NSError {
      return isPermissionError(underlying)
    }
    return false
  }

  // MARK: - profiles.ini parsing

  private func resolveDefaultProfilePath(from iniURL: URL) -> URL? {
    guard let content = try? String(contentsOf: iniURL, encoding: .utf8) else { return nil }

    // Prefer [Install*] with Locked=1 (the actually active profile)
    if let path = Self.resolveProfileFromInstallSection(in: content, supportDir: supportDir) {
      return path
    }

    // Fall back to [Profile*] with Default=1
    return Self.resolveProfileFromProfileSection(in: content, supportDir: supportDir)
  }

  /// Extracts the active profile path from `profiles.ini` content, looking for `[Install*]` with `Locked=1`.
  static func resolveProfileFromInstallSection(in content: String, supportDir: URL) -> URL? {
    var inSection = false
    var path: String?
    var locked = false

    for line in content.components(separatedBy: .newlines) {
      let trimmed = line.trimmingCharacters(in: .whitespaces)
      if trimmed.hasPrefix("[") && trimmed.hasSuffix("]") {
        if inSection, locked, let resolved = path {
          return resolvePath(resolved, isRelative: true, supportDir: supportDir)
        }
        inSection = trimmed.hasPrefix("[Install")
        path = nil
        locked = false
      } else if inSection, trimmed.hasPrefix("Default=") {
        path = String(trimmed.dropFirst("Default=".count))
      } else if inSection, trimmed.hasPrefix("Locked=") {
        let value = String(trimmed.dropFirst("Locked=".count))
        locked = (Int(value) ?? 0) == 1
      }
    }

    if inSection, locked, let resolved = path {
      return resolvePath(resolved, isRelative: true, supportDir: supportDir)
    }
    return nil
  }

  /// Extracts the default profile path from `profiles.ini` content, looking for `[Profile*]` with `Default=1`.
  static func resolveProfileFromProfileSection(in content: String, supportDir: URL) -> URL? {
    var pathValue: String?
    var isRelative: Bool?
    var foundDefault = false

    for line in content.components(separatedBy: .newlines) {
      let trimmed = line.trimmingCharacters(in: .whitespaces)
      if trimmed.hasPrefix("[") && trimmed.hasSuffix("]") {
        if foundDefault, let path = pathValue {
          return resolvePath(path, isRelative: isRelative ?? true, supportDir: supportDir)
        }
        pathValue = nil
        isRelative = nil
        foundDefault = false
      } else if trimmed.hasPrefix("Default=") {
        let value = String(trimmed.dropFirst("Default=".count))
        if value == "1" { foundDefault = true }
      } else if trimmed.hasPrefix("Path=") {
        pathValue = String(trimmed.dropFirst("Path=".count))
      } else if trimmed.hasPrefix("IsRelative=") {
        let value = String(trimmed.dropFirst("IsRelative=".count))
        isRelative = (Int(value) ?? 1) == 1
      }
    }

    if foundDefault, let path = pathValue {
      return resolvePath(path, isRelative: isRelative ?? true, supportDir: supportDir)
    }
    return nil
  }

  /// Resolves a profile path from `profiles.ini` content, sanitizing it against path traversal.
  ///
  /// Gecko browsers support both relative (`IsRelative=1`) and absolute (`IsRelative=0`)
  /// profile paths, so both are kept. `profiles.ini` is user-writable, so `.` and `..`
  /// components are resolved lexically here instead of being passed to Foundation path
  /// APIs: a relative path that would escape `supportDir` is rejected, while absolute
  /// paths are normalized against the filesystem root. The URL is built only from the
  /// resolved, in-bounds components.
  static func resolvePath(_ path: String, isRelative: Bool, supportDir: URL) -> URL? {
    let rawComponents = path.split(separator: "/").map(String.init)
    guard !rawComponents.isEmpty else { return nil }

    let isAbsolute = path.hasPrefix("/")
    guard isRelative || isAbsolute else { return nil }

    let base: URL = isAbsolute ? URL(fileURLWithPath: "/") : supportDir.standardizedFileURL
    var components: [String] = []
    for component in rawComponents {
      if component == "." {
        continue
      }
      if component == ".." {
        if !components.isEmpty {
          components.removeLast()
          continue
        }
        // Nothing left to pop: on relative paths this escapes `supportDir`; on
        // absolute paths `..` at the root is a no-op.
        guard isAbsolute else { return nil }
        continue
      }
      components.append(component)
    }

    return components.reduce(base) { $0.appendingPathComponent($1) }
  }

  // MARK: - Profile lock lookup

  /// Picks the profile whose lock file the tracked process holds open.
  ///
  /// A Gecko process holds `<profile>/.parentlock` open for its whole life (older
  /// builds use `parent.lock`), and also holds an updater lock outside the profile.
  /// Only paths named after a lock count, the updater lock is dropped, and a lock
  /// counts only when its directory holds a `prefs.js` file.
  /// - Parameters:
  ///   - paths: The open file paths of one process.
  ///   - supportDir: The browser's support directory, whose profiles are preferred.
  ///   - homeDirectory: The user's home directory, which locates the updater lock.
  /// - Returns: The locked profile, or `nil` when no open path is a profile lock.
  static func profileFromLockPaths(_ paths: [String], supportDir: URL, homeDirectory: URL) -> URL? {
    let updaterRoot =
      homeDirectory
      .appendingPathComponent("Library/Caches/Mozilla/updates")
      .standardizedFileURL
      .path
    let profileRoot = supportDir.standardizedFileURL.path

    var candidates: [URL] = []
    for path in paths {
      let name = (path as NSString).lastPathComponent
      guard name == ".parentlock" || name == "parent.lock" else { continue }
      let lockURL = URL(fileURLWithPath: path, isDirectory: false)
      guard !isUnder(lockURL.standardizedFileURL.path, root: updaterRoot) else { continue }

      let directory = lockURL.deletingLastPathComponent().standardizedFileURL
      let prefsURL = directory.appendingPathComponent("prefs.js")
      guard FileManager.default.fileExists(atPath: prefsURL.path) else { continue }
      candidates.append(directory)
    }

    return candidates.first { isUnder($0.path, root: profileRoot) } ?? candidates.first
  }

  /// Whether a standardized path is strictly inside a root directory.
  private static func isUnder(_ path: String, root: String) -> Bool {
    path.hasPrefix(root + "/")
  }

  private static func modificationDate(of fileURL: URL) -> Date? {
    let attributes = try? FileManager.default.attributesOfItem(atPath: fileURL.path)
    return attributes?[.modificationDate] as? Date
  }
}

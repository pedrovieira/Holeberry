import Foundation

public protocol ManagedLinkInstalling: Sendable {
  func state() -> ManagedLinkState
  func install() async throws(ManagedLinkError)
  func remove() async throws(ManagedLinkError)
}

/// Installs and removes links from fixed locations into the app.
public struct ManagedLinkInstaller: ManagedLinkInstalling {
  private enum LinkItem {
    case missing
    case owned(destination: String)
    case foreign
  }

  private let bundleURL: URL
  private let privileged: (any PrivilegedLinking)?
  private let links: @Sendable () -> [ManagedLink]

  init(
    bundleURL: URL,
    privileged: (any PrivilegedLinking)?,
    links: @escaping @Sendable () -> [ManagedLink]
  ) {
    self.bundleURL = bundleURL
    self.privileged = privileged
    self.links = links
  }

  public static func agentSkill(bundleURL: URL, home: URL) -> ManagedLinkInstaller {
    let target = bundleURL.appendingPathComponent("Contents/Resources/Skills/holeberry")
    return ManagedLinkInstaller(bundleURL: bundleURL, privileged: nil) {
      var links = [
        ManagedLink(
          location: home.appendingPathComponent(".agents/skills/holeberry"),
          target: target,
          ownedSuffix: ".app/Contents/Resources/Skills/holeberry"
        )
      ]
      if Self.isDirectory(home.appendingPathComponent(".claude")) {
        links.append(
          ManagedLink(
            location: home.appendingPathComponent(".claude/skills/holeberry"),
            target: target,
            ownedSuffix: ".app/Contents/Resources/Skills/holeberry"
          )
        )
      }
      return links
    }
  }

  public func state() -> ManagedLinkState {
    var allInstalled = true
    for link in links() {
      let item = inspect(link)
      if case .foreign = item {
        return .conflict(path: link.location.path)
      }
      if !isInstalled(link, item: item) {
        allInstalled = false
      }
    }
    return allInstalled ? .installed : .notInstalled
  }

  public func install() async throws(ManagedLinkError) {
    guard !isUnsupportedBundleLocation else {
      throw .appNotInstalled
    }
    let currentLinks = links()
    for link in currentLinks where !FileManager.default.fileExists(atPath: link.target.path) {
      throw .targetMissing
    }
    for link in currentLinks {
      if case .foreign = inspect(link) {
        throw .conflict(path: link.location.path)
      }
    }
    for link in currentLinks {
      try await installLink(link)
    }
  }

  public func remove() async throws(ManagedLinkError) {
    let currentLinks = links()
    for link in currentLinks {
      if case .foreign = inspect(link) {
        throw .conflict(path: link.location.path)
      }
    }
    for link in currentLinks {
      try await removeLink(link)
    }
  }

  private var isUnsupportedBundleLocation: Bool {
    let path = bundleURL.path
    return path.hasPrefix("/Volumes/") || path.contains("/AppTranslocation/")
  }

  private func installLink(_ link: ManagedLink) async throws(ManagedLinkError) {
    let item = inspect(link)
    if case .foreign = item {
      throw .conflict(path: link.location.path)
    }
    if isInstalled(link, item: item) {
      return
    }
    do {
      try changeLinkLocally(link, replacing: item)
    } catch {
      guard isPermissionError(error), let privileged = self.privileged else {
        throw failure(error, for: link)
      }
      do {
        try await privileged.createLink(link)
      } catch {
        throw failure(error, for: link)
      }
    }
  }

  private func removeLink(_ link: ManagedLink) async throws(ManagedLinkError) {
    switch inspect(link) {
    case .missing:
      return
    case .foreign:
      throw .conflict(path: link.location.path)
    case .owned:
      break
    }
    do {
      try FileManager.default.removeItem(at: link.location)
    } catch {
      guard isPermissionError(error), let privileged = self.privileged else {
        throw failure(error, for: link)
      }
      do {
        try await privileged.removeLink(link)
      } catch {
        throw failure(error, for: link)
      }
    }
  }

  private func failure(_ error: any Error, for link: ManagedLink) -> ManagedLinkError {
    let linkError: ManagedLinkError
    if let known = error as? ManagedLinkError {
      linkError = known
    } else {
      linkError = .failed(error.localizedDescription)
    }
    if case .failed = linkError, case .foreign = inspect(link) {
      return .conflict(path: link.location.path)
    }
    return linkError
  }

  private func changeLinkLocally(_ link: ManagedLink, replacing item: LinkItem) throws {
    let fileManager = FileManager.default
    if case .owned = item {
      try fileManager.removeItem(at: link.location)
    }
    try fileManager.createDirectory(
      at: link.location.deletingLastPathComponent(),
      withIntermediateDirectories: true
    )
    try fileManager.createSymbolicLink(atPath: link.location.path, withDestinationPath: link.target.path)
  }

  private func inspect(_ link: ManagedLink) -> LinkItem {
    let fileManager = FileManager.default
    do {
      let attributes = try fileManager.attributesOfItem(atPath: link.location.path)
      guard attributes[.type] as? FileAttributeType == .typeSymbolicLink else {
        return .foreign
      }
      let destination = try fileManager.destinationOfSymbolicLink(atPath: link.location.path)
      return destination.hasSuffix(link.ownedSuffix) ? .owned(destination: destination) : .foreign
    } catch {
      let nsError = error as NSError
      if nsError.domain == NSCocoaErrorDomain, nsError.code == NSFileReadNoSuchFileError {
        return .missing
      }
      if nsError.domain == NSPOSIXErrorDomain, nsError.code == Int(ENOENT) || nsError.code == Int(ENOTDIR) {
        return .missing
      }
      return .foreign
    }
  }

  private func isInstalled(_ link: ManagedLink, item: LinkItem) -> Bool {
    guard case .owned(let destination) = item else {
      return false
    }
    return destination == link.target.path && FileManager.default.fileExists(atPath: link.target.path)
  }

  private func isPermissionError(_ error: any Error) -> Bool {
    let nsError = error as NSError
    if nsError.domain == NSCocoaErrorDomain, nsError.code == NSFileWriteNoPermissionError {
      return true
    }
    if nsError.domain == NSPOSIXErrorDomain, nsError.code == Int(EACCES) || nsError.code == Int(EPERM) {
      return true
    }
    if let underlying = nsError.userInfo[NSUnderlyingErrorKey] as? NSError {
      return underlying.domain == NSPOSIXErrorDomain
        && (underlying.code == Int(EACCES) || underlying.code == Int(EPERM))
    }
    return false
  }

  private static func isDirectory(_ url: URL) -> Bool {
    var isFolder: ObjCBool = false
    let exists = FileManager.default.fileExists(atPath: url.path, isDirectory: &isFolder)
    return exists && isFolder.boolValue
  }
}

extension ManagedLinkInstaller {
  public static func commandLineTool(bundleURL: URL) -> ManagedLinkInstaller {
    let link = ManagedLink(
      location: URL(fileURLWithPath: "/usr/local/bin/holeberry"),
      target: bundleURL.appendingPathComponent("Contents/Helpers/holeberry"),
      ownedSuffix: ".app/Contents/Helpers/holeberry"
    )
    return ManagedLinkInstaller(bundleURL: bundleURL, privileged: OsascriptPrivilegedLinker()) {
      [link]
    }
  }
}

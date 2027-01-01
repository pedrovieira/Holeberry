import Foundation

/// A symbolic link from a fixed location into the app.
public struct ManagedLink: Equatable, Sendable {
  public let location: URL
  public let target: URL
  /// The end of a destination that marks a link as made by Holeberry,
  /// such as ".app/Contents/Helpers/holeberry".
  public let ownedSuffix: String
}

/// The state of all links managed by one installer.
public enum ManagedLinkState: Equatable, Sendable {
  case notInstalled
  case installed
  case conflict(path: String)
}

/// An error from installing, removing or reporting managed links.
public enum ManagedLinkError: Error, Equatable, Sendable {
  case conflict(path: String)
  case appNotInstalled
  case targetMissing
  case cancelled
  case failed(String)
}

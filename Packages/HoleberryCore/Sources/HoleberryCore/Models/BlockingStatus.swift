import Foundation

/// What is known about a server's disable timer.
public enum DisableTimer: Equatable, Sendable {
  /// The server reports the remaining time, in seconds.
  case remaining(TimeInterval)
  /// The server says that there is no deadline.
  case indefinite
  /// The deadline could not be learned.
  case unknown
}

/// Whether Pi-hole blocking is enabled or disabled, with the server-reported disable timer state.
public enum BlockingStatus: Equatable, Sendable {
  case enabled
  case disabled(DisableTimer)
}

import Sparkle

/// What the updater can do with a "Check for Updates…" click.
enum UpdateCheckState {
  /// Starts a check, or brings an open update window to the front.
  case ready
  /// Busy with a background check or download; a click would do nothing.
  case checking
  /// Cannot check and has no session, for example after a failed start.
  case unavailable

  init(canCheckForUpdates: Bool, sessionInProgress: Bool) {
    if canCheckForUpdates {
      self = .ready
    } else {
      self = sessionInProgress ? .checking : .unavailable
    }
  }
}

extension SPUUpdater {
  var updateCheckState: UpdateCheckState {
    UpdateCheckState(canCheckForUpdates: canCheckForUpdates, sessionInProgress: sessionInProgress)
  }
}

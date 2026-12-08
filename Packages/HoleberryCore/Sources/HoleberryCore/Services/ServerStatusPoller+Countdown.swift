import Foundation

extension ServerStatusPoller {
  // MARK: - Countdown

  func hasDisabledServers() -> Bool {
    blockingStatuses.values.contains { status in
      if case .disabled = status { return true }
      return false
    }
  }

  /// Keeps the countdown pill and the timer-end re-check tracking the server's
  /// actual timer: when no local countdown is running but a server reports a
  /// time-boxed disable, run the countdown from its remaining time. Covers
  /// disables initiated outside the app, relaunches mid-unblock, and server
  /// timer resets.
  func syncCountdownWithServerRemaining() {
    guard !timerManager.isRunning else { return }
    var remaining: TimeInterval = 0
    for status in blockingStatuses.values {
      if case .disabled(let seconds) = status, let seconds {
        remaining = max(remaining, seconds)
      }
    }
    guard remaining > 5 else { return }
    timerManager.start(duration: remaining)
  }

  /// Fires `onBlockingRestoredAutomatically` once the last disabled server re-enables
  /// via poll. Manual re-enables never reach this path.
  func notifyIfAutoReenabled(previousDisabledIDs: Set<UUID>) {
    guard !previousDisabledIDs.isEmpty else { return }
    let autoReenabled = previousDisabledIDs.filter { blockingStatuses[$0] == .enabled }
    let anyStillDisabled = blockingStatuses.values.contains { status in
      if case .disabled = status { return true }
      return false
    }
    if !autoReenabled.isEmpty, !anyStillDisabled {
      onBlockingRestoredAutomatically?(autoReenabled)
      // The unblock has ended — drop any re-armed countdown so the pill
      // doesn't outlive the transition.
      timerManager.cancel()
    }
  }
}

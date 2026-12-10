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
  /// actual state: a running time-boxed countdown owns the pill; otherwise a
  /// server-reported disable starts the countdown from its remaining time, or
  /// the indefinite timer when none is reported, and an indefinite timer with
  /// nothing left disabled is cancelled. Covers disables initiated outside the
  /// app, relaunches mid-unblock, and server timer resets. A time-boxed disable
  /// wins over an indefinite one so the menu shows the countdown.
  func syncCountdownWithServerRemaining() {
    // A running time-boxed countdown ends itself and drives the expiry re-check.
    if timerManager.isRunning, timerManager.totalDuration != nil {
      return
    }
    var remaining: TimeInterval = 0
    var hasIndefiniteDisable = false
    for status in blockingStatuses.values {
      switch status {
      case .enabled:
        continue
      case .disabled(let seconds?):
        remaining = max(remaining, seconds)
      case .disabled(nil):
        hasIndefiniteDisable = true
      }
    }
    // Ignore the last few seconds: the server's timer lags the local one, and the
    // expiry re-check already covers that window. Re-arming here would flash a
    // short pill that expires and re-checks again.
    if remaining > 5 {
      timerManager.start(duration: remaining)
      return
    }
    if hasIndefiniteDisable {
      if !timerManager.isRunning {
        timerManager.start(duration: nil)
      }
      return
    }
    // An indefinite timer outlived its disable: the server re-enabled or dropped out.
    if timerManager.isRunning {
      timerManager.cancel()
    }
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

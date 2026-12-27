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
  /// state, covering disables initiated outside the app, relaunches mid-unblock,
  /// and server timer resets:
  ///
  /// 1. An indefinite disable on any server shows the indefinite timer, even
  ///    over a running time-boxed countdown: blocking stays off after the
  ///    shorter timer ends, so the pill must not promise a return.
  /// 2. A running time-boxed countdown is left to finish.
  /// 3. An unknown timer shows the indefinite timer.
  /// 4. A reported remaining time starts the countdown.
  /// 5. An indefinite timer with nothing left disabled is cancelled.
  func syncCountdownWithServerRemaining() {
    var remaining: TimeInterval = 0
    var hasIndefiniteDisable = false
    var hasUnknownDisable = false
    for status in blockingStatuses.values {
      switch status {
      case .enabled:
        continue
      case .disabled(.remaining(let seconds)):
        remaining = max(remaining, seconds)
      case .disabled(.indefinite):
        hasIndefiniteDisable = true
      case .disabled(.unknown):
        hasUnknownDisable = true
      }
    }
    // An indefinite disable wins over a running time-boxed countdown.
    if hasIndefiniteDisable {
      startIndefiniteTimerIfNeeded()
      return
    }
    // A running time-boxed countdown ends itself and drives the expiry re-check.
    if timerManager.isRunning, timerManager.totalDuration != nil {
      return
    }
    // A v5 server behind a proxy can hide its timer file, so an unknown report
    // must not replace a running countdown; otherwise it shows the indefinite timer.
    if hasUnknownDisable {
      startIndefiniteTimerIfNeeded()
      return
    }
    // Ignore the last few seconds: the server's timer lags the local one, and the
    // expiry re-check already covers that window. Re-arming here would flash a
    // short pill that expires and re-checks again.
    if remaining > 5 {
      timerManager.start(duration: remaining)
      return
    }
    // An indefinite timer outlived every disable: the servers re-enabled or dropped out.
    if timerManager.isRunning, !hasDisabledServers() {
      timerManager.cancel()
    }
  }

  /// Starts the indefinite timer unless one already runs. A running time-boxed
  /// countdown is replaced; restarting a running indefinite timer would publish
  /// a needless change to the pill.
  private func startIndefiniteTimerIfNeeded() {
    guard !(timerManager.isRunning && timerManager.totalDuration == nil) else { return }
    timerManager.start(duration: nil)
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

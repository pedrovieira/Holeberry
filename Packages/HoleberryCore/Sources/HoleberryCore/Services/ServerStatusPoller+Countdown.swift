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

  /// Recalculates the shared countdown after a change to one server, using the
  /// fresh statuses read for every server and the servers paused before the
  /// change. An indefinite pause wins; with no paused server the timer stops;
  /// otherwise the longest reported time shows, while an unknown end time keeps
  /// a running countdown unless a longer time is known.
  func recalculateCountdown(pausedBefore: Set<UUID>) {
    let hiddenIDs = hiddenEndTimeServerIDs(pausedBefore: pausedBefore)
    let hasIndefiniteDisable = blockingStatuses.values.contains { $0 == .disabled(.indefinite) }
    if hasIndefiniteDisable {
      startIndefiniteTimerIfNeeded()
      return
    }
    if !hasDisabledServers(), hiddenIDs.isEmpty {
      timerManager.cancel()
      return
    }
    if hiddenIDs.isEmpty {
      if let longest = reportedRemainingTimes().max() {
        timerManager.start(duration: longest)
      }
      return
    }
    if timerManager.isRunning, timerManager.totalDuration == nil {
      // An indefinite timer already runs; restarting it would publish a needless change.
      return
    }
    let candidates = reportedRemainingTimes()
    if let longest = candidates.max() {
      if timerManager.isRunning, timerManager.remainingSeconds >= longest {
        return
      }
      timerManager.start(duration: longest)
    } else if !timerManager.isRunning {
      startIndefiniteTimerIfNeeded()
    }
  }

  /// Servers whose end time cannot be known: they report an unknown timer, or
  /// they were paused before a read that returned no status for them.
  private func hiddenEndTimeServerIDs(pausedBefore: Set<UUID>) -> Set<UUID> {
    var hidden = Set(
      blockingStatuses.compactMap { id, status in
        if status == .disabled(.unknown) { return id }
        return nil
      })
    for id in pausedBefore where blockingStatuses[id] == nil {
      hidden.insert(id)
    }
    return hidden
  }

  /// Remaining times reported by disabled servers.
  private func reportedRemainingTimes() -> [TimeInterval] {
    blockingStatuses.values.compactMap { status in
      guard case .disabled(.remaining(let seconds)) = status else { return nil }
      return seconds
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

import Foundation
import HoleberryCore

/// Test `PollScheduler` that records start/stop calls and lets tests fire ticks
/// manually. Mirrors the real scheduler's contract: ticks only fire while started.
@MainActor
public final class MockPollScheduler: PollScheduler {
  public private(set) var startCount = 0
  public private(set) var stopCount = 0
  public private(set) var lastInterval: TimeInterval?
  public private(set) var isRunning = false
  private var onTick: (@MainActor () async -> Void)?

  public init() {}

  public func start(interval: TimeInterval, onTick: @escaping @MainActor () async -> Void) {
    startCount += 1
    lastInterval = interval
    self.onTick = onTick
    isRunning = true
  }

  public func stop() {
    stopCount += 1
    isRunning = false
  }

  /// Fires one tick. No-op while stopped, mirroring the real scheduler.
  public func fireTick() async {
    guard isRunning, let onTick else { return }
    await onTick()
  }
}

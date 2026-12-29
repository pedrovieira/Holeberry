import Combine
import Defaults
import Foundation
import OSLog

/// Starts and stops the agent socket listener as the access setting changes.
@MainActor
public final class AgentAccessController {
  private let defaultsSuite: UserDefaults
  private let confirming: any AgentConfirming
  private let scheduler: any PollScheduler
  private let checkInterval: TimeInterval
  private let makeListener: () -> any AgentSocketListening
  private let logger = Logger(subsystem: Logger.appSubsystem, category: "agent")
  private var cancellable: AnyCancellable?
  private var listener: (any AgentSocketListening)?
  private var lastEnabled: Bool?
  private var lastStartError: AgentSocketError?

  public init(
    defaultsSuite: UserDefaults = .standard,
    confirming: any AgentConfirming,
    scheduler: any PollScheduler = TaskPollScheduler(),
    checkInterval: TimeInterval = 10,
    makeListener: @escaping () -> any AgentSocketListening
  ) {
    self.defaultsSuite = defaultsSuite
    self.confirming = confirming
    self.scheduler = scheduler
    self.checkInterval = checkInterval
    self.makeListener = makeListener
  }

  public func start() {
    guard cancellable == nil else { return }
    lastEnabled = nil
    cancellable = Defaults.publisher(.agentAccessEnabled(suite: defaultsSuite))
      .receive(on: DispatchQueue.main)
      .sink { [weak self] change in
        self?.apply(enabled: change.newValue)
      }
  }

  public func stop() {
    cancellable?.cancel()
    cancellable = nil
    scheduler.stop()
    lastStartError = nil
    stopListenerAndDecline()
  }

  private func apply(enabled: Bool) {
    guard lastEnabled != enabled else { return }
    lastEnabled = enabled
    if enabled {
      scheduler.start(interval: checkInterval) { [weak self] in
        self?.checkListener()
      }
    } else {
      scheduler.stop()
      lastStartError = nil
      stopListenerAndDecline()
    }
  }

  private func checkListener() {
    if let listener {
      if listener.isAtPath {
        return
      }
      logger.notice("Agent socket file was removed or replaced")
      stopListenerAndDecline()
    }
    startListener()
  }

  private func startListener() {
    guard listener == nil else { return }
    let candidate = makeListener()
    do {
      try candidate.start()
      listener = candidate
      lastStartError = nil
    } catch {
      if lastStartError != error {
        lastStartError = error
        logger.error(
          "Agent socket listener did not start: \(String(describing: error), privacy: .public)"
        )
      }
    }
  }

  private func stopListenerAndDecline() {
    guard let listener else { return }
    listener.stop()
    self.listener = nil
    confirming.declinePending()
  }
}

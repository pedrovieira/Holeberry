import Combine
import Defaults
import Foundation
import OSLog

/// Starts and stops the agent socket listener as the access setting changes.
@MainActor
public final class AgentAccessController {
  private let defaultsSuite: UserDefaults
  private let confirming: any AgentConfirming
  private let makeListener: () -> any AgentSocketListening
  private let logger = Logger(subsystem: Logger.appSubsystem, category: "agent")
  private var cancellable: AnyCancellable?
  private var listener: (any AgentSocketListening)?
  private var lastEnabled: Bool?

  public init(
    defaultsSuite: UserDefaults = .standard,
    confirming: any AgentConfirming,
    makeListener: @escaping () -> any AgentSocketListening
  ) {
    self.defaultsSuite = defaultsSuite
    self.confirming = confirming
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
    stopListenerAndDecline()
  }

  private func apply(enabled: Bool) {
    guard lastEnabled != enabled else { return }
    lastEnabled = enabled
    if enabled {
      startListener()
    } else {
      stopListenerAndDecline()
    }
  }

  private func startListener() {
    guard listener == nil else { return }
    let candidate = makeListener()
    do {
      try candidate.start()
      listener = candidate
    } catch {
      logger.error(
        "Agent socket listener did not start: \(String(describing: error), privacy: .public)"
      )
    }
  }

  private func stopListenerAndDecline() {
    guard let listener else { return }
    listener.stop()
    self.listener = nil
    confirming.declinePending()
  }
}

import AppKit
import Combine
import Foundation
import OSLog

/// Observes NSWorkspace notifications to track the last-seen browser process.
/// The cache persists until a different browser process is detected, that
/// process is quit, or this object is deallocated.
public protocol AppFocusMonitoring: AnyObject, Sendable {
  @MainActor var lastSeenProcess: BrowserProcess? { get }
}

public final class AppFocusMonitor: ObservableObject, AppFocusMonitoring, @unchecked Sendable {
  @MainActor @Published public private(set) var lastSeenProcess: BrowserProcess?

  private var activationObserver: (any NSObjectProtocol)?
  private var terminationObserver: (any NSObjectProtocol)?
  private let logger = Logger(subsystem: Logger.appSubsystem, category: "app-focus")

  private let notificationCenter: NotificationCenter
  private let applicationExtractor: (Notification) -> RunningApplicationInfo?

  public init(
    notificationCenter: NotificationCenter,
    applicationExtractor: @escaping (Notification) -> RunningApplicationInfo?
  ) {
    self.notificationCenter = notificationCenter
    self.applicationExtractor = applicationExtractor

    // The observers run on the main queue, so state is updated before the notification returns.
    activationObserver = notificationCenter.addObserver(
      forName: NSWorkspace.didActivateApplicationNotification,
      object: nil,
      queue: .main
    ) { [weak self] notification in
      guard
        let self,
        let info = self.applicationExtractor(notification),
        let process = BrowserProcess(application: info)
      else { return }
      let browser = process.browser
      let bundleIdentifier = info.bundleIdentifier
      let processIdentifier = Int(info.processIdentifier)
      MainActor.assumeIsolated {
        self.lastSeenProcess = process
        self.logger.debug(
          "Browser detected: \(browser.appName) (\(bundleIdentifier, privacy: .public)) pid \(processIdentifier)"
        )
      }
    }

    terminationObserver = notificationCenter.addObserver(
      forName: NSWorkspace.didTerminateApplicationNotification,
      object: nil,
      queue: .main
    ) { [weak self] notification in
      guard
        let self,
        let info = self.applicationExtractor(notification)
      else { return }
      let processIdentifier = Int(info.processIdentifier)
      MainActor.assumeIsolated {
        // A profile manager runs every profile as its own process of the same
        // app, so the pid tells the terminated profile from the tracked one.
        guard let tracked = self.lastSeenProcess,
          tracked.application.processIdentifier == info.processIdentifier,
          tracked.application.bundleIdentifier == info.bundleIdentifier
        else { return }
        self.lastSeenProcess = nil
        self.logger.debug(
          "Browser terminated: \(info.bundleIdentifier, privacy: .public) pid \(processIdentifier)"
        )
      }
    }
  }

  deinit {
    if let activationObserver { notificationCenter.removeObserver(activationObserver) }
    if let terminationObserver { notificationCenter.removeObserver(terminationObserver) }
  }
}

import AppKit
import Defaults
import Foundation
import OSLog

// MARK: - Protocol

@MainActor
public protocol BrowserTabCoordinating {
  func resolve() -> ResolvedBrowserTab
  func requestPermissionIfNeededAndResolve() async -> ResolvedBrowserTab
  var lastSeenBrowser: Browser? { get }
}

/// Coordinates browser tab detection: tracks the last-seen browser via
/// AppFocusMonitor, checks its access state, and fetches the URL.
@MainActor
public final class BrowserTabCoordinator: BrowserTabCoordinating {
  private let monitor: any AppFocusMonitoring
  private let defaultsSuite: UserDefaults
  private let strategyFactory: any UrlFetchingStrategyFactory
  private let logger = Logger(subsystem: Logger.appSubsystem, category: "browser-tab")
  private var isRequestingAccess = false

  public init(
    monitor: any AppFocusMonitoring,
    strategyFactory: any UrlFetchingStrategyFactory,
    defaultsSuite: UserDefaults = .standard
  ) {
    self.monitor = monitor
    self.strategyFactory = strategyFactory
    self.defaultsSuite = defaultsSuite
  }

  // MARK: - Resolve (read-only)

  /// Resolves the current browser tab state without side effects.
  public func resolve() -> ResolvedBrowserTab {
    guard isEnabled else {
      return .disabled
    }

    guard let process = monitor.lastSeenProcess else {
      return .noBrowser
    }

    return resolve(process: process)
  }

  private var isEnabled: Bool {
    Defaults[.browserTabUnblockEnabled(suite: defaultsSuite)]
  }

  private func resolve(process: BrowserProcess) -> ResolvedBrowserTab {
    let browser = process.browser
    let strategy = strategyFactory.strategy(for: process)
    switch strategy.accessState() {
    case .allowed:
      break
    case .notDetermined:
      return .permissionNeeded(browser)
    case .denied(let pane):
      return .permissionDenied(browser, pane)
    }

    guard let domain = strategy.getCurrentURL()?.domain else {
      return .noURL(browser)
    }
    return .url(browser, domain)
  }

  // MARK: - Request Permission & Resolve

  /// Shows the OS consent dialog when the state allows one, then resolves.
  /// `.notDetermined` is the only promptable state, and the strategy owns the
  /// mechanism that may fix it — this type never names one directly. A request
  /// that arrives while one is already in flight returns the current resolution
  /// without asking the strategy again. The result after the dialog describes
  /// the browser the request was for, even if focus moved meanwhile.
  public func requestPermissionIfNeededAndResolve() async -> ResolvedBrowserTab {
    let result = resolve()
    guard case .permissionNeeded = result else { return result }
    guard !isRequestingAccess else { return result }
    guard let process = monitor.lastSeenProcess else { return result }
    let strategy = strategyFactory.strategy(for: process)
    isRequestingAccess = true
    defer { isRequestingAccess = false }
    await strategy.requestAccess()
    guard isEnabled else { return .disabled }
    return resolve(process: process)
  }

  // MARK: - Browser Icon

  /// The last-seen browser from the app-focus monitor.
  public var lastSeenBrowser: Browser? { monitor.lastSeenProcess?.browser }
}

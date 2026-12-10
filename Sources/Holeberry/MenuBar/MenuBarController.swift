import AppKit
import Combine
import Defaults
import HoleberryCore
import OSLog
import Sparkle

// swiftlint:disable file_length

@MainActor
final class MenuBarController: NSObject {
  private let statusItem: NSStatusItem
  private let timerManager: TimerManager
  private let serverOperator: any ServerOperating
  private let domainUnblocker: any DomainUnblocking
  private let browserUnblockPresenter: BrowserDomainUnblockPresenter
  private let reachability: ReachabilityMonitor
  private let statusMonitor: ServerStatusPoller
  private let browserTabCoordinator: BrowserTabCoordinator
  private let localIPAddressResolver: any LocalIPAddressProviding
  private let updater: SPUUpdater
  private let notificationCoordinator: NotificationCoordinator
  private let gravityOutcomeNotifier: GravityOutcomeNotifier
  private let defaultsSuite: UserDefaults
  private let settingsWindowController: SettingsWindowController
  private let menuBuilder = MenuBuilder()

  private var cancellables = Set<AnyCancellable>()
  private let logger = Logger(subsystem: Logger.appSubsystem, category: "menu-bar")

  // Menu lifecycle
  private let rootMenu = NSMenu()
  /// Retains the action target for the items currently in `rootMenu`.
  /// Kept past menu close so late action dispatch still finds its target.
  private var currentMenu: MainStatusBarMenu?

  // Browser icon cache
  private var appIconCache: [String: NSImage] = [:]

  // MARK: - Countdown view

  private let statusItemButton = StatusItemButton()

  init(
    timerManager: TimerManager,
    serverOperator: any ServerOperating,
    domainUnblocker: any DomainUnblocking,
    browserUnblockPresenter: BrowserDomainUnblockPresenter,
    reachability: ReachabilityMonitor,
    statusMonitor: ServerStatusPoller,
    browserTabCoordinator: BrowserTabCoordinator,
    localIPAddressResolver: any LocalIPAddressProviding,
    updater: SPUUpdater,
    notificationCoordinator: NotificationCoordinator,
    gravityOutcomeNotifier: GravityOutcomeNotifier,
    defaultsSuite: UserDefaults = .standard,
    settingsWindowController: SettingsWindowController
  ) {
    self.timerManager = timerManager
    self.serverOperator = serverOperator
    self.domainUnblocker = domainUnblocker
    self.browserUnblockPresenter = browserUnblockPresenter
    self.reachability = reachability
    self.statusMonitor = statusMonitor
    self.browserTabCoordinator = browserTabCoordinator
    self.localIPAddressResolver = localIPAddressResolver
    self.updater = updater
    self.notificationCoordinator = notificationCoordinator
    self.gravityOutcomeNotifier = gravityOutcomeNotifier
    self.defaultsSuite = defaultsSuite
    self.settingsWindowController = settingsWindowController

    statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)

    super.init()

    configureStatusItem()
    configureMenu()
    observeTimer()
    pollInitialStatus()
    setupReachability()
  }

  // MARK: - Status Item

  private func configureStatusItem() {
    guard let button = statusItem.button else { return }
    let image = NSImage(named: "StatusBar")
    image?.size = NSSize(width: 20, height: 20)
    button.image = image
    button.image?.isTemplate = true
  }

  private func configureMenu() {
    rootMenu.autoenablesItems = false
    rootMenu.delegate = self
    statusItem.menu = rootMenu
  }

  // swiftlint:disable:next function_body_length
  private func rebuildRootMenu() {
    // Refresh data in the background for next time, but show the menu now with cached data
    statusMonitor.pollNow()

    let browserTabStatus = browserTabCoordinator.resolve()
    let browserIcon = browserTabStatus.browser.flatMap { resolveBrowserIcon(for: $0) }

    let gravityState: GravityMenuState
    if !Defaults[.showGravityMenuItem(suite: defaultsSuite)] {
      gravityState = .hidden
    } else if !serverOperator.servers.isEmpty,
      serverOperator.servers.allSatisfy({ !$0.capabilities.blocklistRefresh.isAvailable })
    {
      // No configured instance can refresh blocklists via the API; show a
      // "last updated" row instead.
      gravityState = .noUpdateCapableInstances
    } else if statusMonitor.isGravityUpdating {
      gravityState = .updating
    } else {
      gravityState = .ready(completedAt: statusMonitor.gravityCompletedAt)
    }

    let builtMenu = menuBuilder.buildMenu(
      actions: MenuActions(
        openAppSettings: { [settingsWindowController] in settingsWindowController.showWindow() },
        checkForUpdates: { [updater] in updater.checkForUpdates() },
        disableBlocking: { [serverOperator, statusMonitor] duration in
          guard !serverOperator.servers.isEmpty else { return }
          Task {
            await statusMonitor.applyBlockingChange(enabled: false, duration: duration)
          }
        },
        reEnableBlocking: { [statusMonitor] in
          Task {
            await statusMonitor.applyBlockingChange(enabled: true, duration: nil)
          }
        },
        triggerGravityUpdate: { [weak self, statusMonitor] in
          Task {
            let outcomes = await statusMonitor.applyGravityUpdate()
            self?.handleGravityOutcomes(outcomes)
          }
        },
        disableURL: { [weak self] domain, duration, source in
          self?.unblockDomain(domain: domain, duration: duration, source: source)
        },
        addToAllowlist: { [weak self] domain, source in
          self?.unblockDomain(domain: domain, duration: nil, source: source)
        },
        enableBrowserPermission: { [weak self] in
          self?.handleEnableBrowserPermission()
        },
        openBrowserPermissionSettings: { [weak self] pane in
          self?.openBrowserPermissionSettings(for: pane)
        }
      ),
      isTimerDisabled: timerManager.isRunning,
      recentBlockedProvider: { [statusMonitor] in statusMonitor.recentBlocked },
      userIP: localIPAddressResolver.localIPAddress(),
      showAllClients: Defaults[.showAllClientsRecentBlocked(suite: defaultsSuite)],
      showPerInstanceStats: Defaults[.showPerInstanceStats(suite: defaultsSuite)],
      durations: Defaults[.unblockDurations(suite: defaultsSuite)],
      isConnected: reachability.isConnected,
      connectionStatuses: statusMonitor.connectionStatuses,
      connectionStates: statusMonitor.connectionStates,
      blockingStatuses: statusMonitor.blockingStatuses,
      gravityState: gravityState,
      querySummaries: statusMonitor.querySummaries,
      servers: serverOperator.servers,
      browserTabStatus: browserTabStatus,
      browserIcon: browserIcon
    )
    // MainStatusBarMenu retains the action target that the items reference weakly,
    // so keep it alive past menu close.
    let items = builtMenu.items
    builtMenu.removeAllItems()
    rootMenu.removeAllItems()
    for item in items {
      rootMenu.addItem(item)
    }
    currentMenu = builtMenu
  }

  // MARK: - Timer Observation

  private func observeTimer() {
    timerManager.$isRunning
      .combineLatest(timerManager.$remainingSeconds, timerManager.$totalDuration)
      .receive(on: DispatchQueue.main)
      .sink { [weak self] isRunning, remaining, totalDuration in
        self?.updateDisplay(
          isRunning: isRunning,
          remaining: remaining,
          totalDuration: totalDuration
        )
      }
      .store(in: &cancellables)
  }

  private func ensureCustomViewIsShowing() {
    guard let button = statusItem.button else { return }
    guard statusItemButton.superview !== button else { return }
    button.image = nil
    button.title = ""
    statusItemButton.frame = button.bounds
    statusItemButton.autoresizingMask = [.width, .height]
    button.addSubview(statusItemButton)
  }

  private func animatePillWidth(to width: CGFloat) {
    let current = statusItem.length
    guard abs(current - width) > 0.5 else { return }
    statusItem.length = width
  }

  private func updateDisplay(isRunning: Bool, remaining: TimeInterval, totalDuration: TimeInterval?) {
    if isRunning && remaining > 0 {
      // Timed countdown — use custom view
      ensureCustomViewIsShowing()
      statusItemButton.update(
        remainingSeconds: remaining,
        totalDuration: totalDuration,
        formattedTime: timerManager.formattedTime
      )
      animatePillWidth(to: statusItemButton.preferredWidth)
      statusItemButton.setAccessibilityLabel(
        "Pi-hole disabled, \(timerManager.formattedTime) remaining"
      )
    } else if isRunning {
      // Indefinite — use custom view with "∞"
      ensureCustomViewIsShowing()
      statusItemButton.update(
        remainingSeconds: 0,
        totalDuration: nil as TimeInterval?,
        formattedTime: "\u{221E}"
      )
      animatePillWidth(to: statusItemButton.preferredWidth)
      statusItemButton.setAccessibilityLabel("Pi-hole disabled indefinitely")
    } else {
      // Blocking active — revert to normal button
      if statusItemButton.superview != nil {
        statusItemButton.removeFromSuperview()
        statusItem.length = NSStatusItem.variableLength
      }
      guard let button = statusItem.button else { return }
      configureStatusItem()
      button.title = ""
      button.setAccessibilityLabel("Pi-hole blocking active")
    }
  }

  // MARK: - Initial Status

  private func pollInitialStatus() {
    guard let server = serverOperator.servers.first else { return }
    Task {
      let statuses = await serverOperator.getBlockingStatus(scope: .all)
      if case .success(let status) = statuses[server.id] {
        switch status {
        case .enabled:
          timerManager.cancel()
        case .disabled(let remaining):
          if let remaining, remaining > 0 {
            timerManager.start(duration: remaining)
          } else {
            timerManager.start(duration: nil)
          }
        }
      }
    }
  }

  // MARK: - Reachability

  private func setupReachability() {
    reachability.onConnect = { [weak self] in
      Task { self?.statusMonitor.pollNow() }
    }
  }

  // MARK: - Temp Unblock

  /// Unblocks by action source: browser-tab actions check query history first;
  /// Recently Blocked actions write directly.
  static func unblock(
    from source: DomainActionSource,
    browserUnblock: (@escaping @MainActor () async -> Void) async -> Void,
    directUnblock: @escaping @MainActor () -> Void
  ) async {
    switch source {
    case .recentlyBlocked:
      directUnblock()
    case .browserTab:
      await browserUnblock { directUnblock() }
    }
  }

  private func unblockDomain(domain: String, duration: TimeInterval?, source: DomainActionSource) {
    Task { [weak self] in
      guard let self else { return }
      await Self.unblock(
        from: source,
        browserUnblock: { [browserUnblockPresenter] direct in
          await browserUnblockPresenter.run(domain: domain, duration: duration, direct: direct)
        },
        directUnblock: {
          if let duration {
            self.performTempUnblock(domain: domain, duration: duration)
          } else {
            self.addToAllowlist(domain: domain)
          }
        })
    }
  }

  private func performTempUnblock(domain: String, duration: TimeInterval) {
    Task {
      do {
        let failureOrder = serverOperator.servers.map(\.id)
        let results = await domainUnblocker.unblock(domain: domain.withoutWWW, duration: duration)
        let outcomes = try results.successfulOutcomes(failureOrder: failureOrder)
        notificationCoordinator.scheduleDomainUnblockNoOps(
          outcomes, domain: domain, labelFor: serverOperator.displayLabel(for:)
        )
      } catch {
        notificationCoordinator.schedule(.unblockFailed(domain: domain, error: error.localizedDescription))
      }
    }
  }

  // MARK: - Gravity

  private func handleGravityOutcomes(_ outcomes: [UUID: GravityUpdateOutcome]) {
    gravityOutcomeNotifier.notify(outcomes)
  }

  // MARK: - Add to Allowlist

  private func addToAllowlist(domain: String) {
    Task {
      let failureOrder = serverOperator.servers.map(\.id)
      let results = await domainUnblocker.unblock(domain: domain.withoutWWW, duration: nil)
      let outcomes = (try? results.successfulOutcomes(failureOrder: failureOrder)) ?? [:]
      notificationCoordinator.scheduleDomainUnblockNoOps(
        outcomes, domain: domain, labelFor: serverOperator.displayLabel(for:)
      )
    }
  }

  // MARK: - Browser Icon

  private func resolveBrowserIcon(for browser: Browser) -> NSImage? {
    let bundleID = browser.bundleID
    if let cached = appIconCache[bundleID] {
      return cached
    }

    guard
      let app = NSRunningApplication.runningApplications(
        withBundleIdentifier: bundleID
      ).first,
      let icon = app.resizedIcon(size: NSRunningApplication.menuBarIconSize)
    else { return nil }
    appIconCache[bundleID] = icon
    return icon
  }

  // MARK: - Enable Browser Permission

  private func handleEnableBrowserPermission() {
    _ = browserTabCoordinator.requestPermissionIfNeededAndResolve()
    // Reopen the menu so the refreshed permission state is visible.
    statusItem.button?.performClick(nil)
  }

  // MARK: - Browser Permission Settings

  /// Opens the System Settings pane that can fix the browser's permission state.
  private func openBrowserPermissionSettings(for pane: PermissionSettingsPane) {
    if let url = pane.systemSettingsURL {
      NSWorkspace.shared.open(url)
    }
  }

  // MARK: - Check for Updates

  @objc private func checkForUpdates() {
    updater.checkForUpdates()
  }
}

// MARK: - NSMenuDelegate

extension MenuBarController: NSMenuDelegate {
  func menuNeedsUpdate(_ menu: NSMenu) {
    guard menu === rootMenu else { return }
    rebuildRootMenu()
  }

  func menuWillOpen(_ menu: NSMenu) {
    guard menu === rootMenu else { return }
    statusItemButton.isMenuOpen = true
  }

  func menuDidClose(_ menu: NSMenu) {
    guard menu === rootMenu else { return }
    statusItemButton.isMenuOpen = false
  }
}

import AppKit
import Combine
import Defaults
import HoleberryCore
import KeyboardShortcuts
import OSLog

@MainActor
final class ShortcutController {
  private let logger = Logger(subsystem: Logger.appSubsystem, category: "shortcuts")
  private let serverCatalog: any ServerCatalog
  private let domainUnblocker: any DomainUnblocking
  private let browserUnblockPresenter: BrowserDomainUnblockPresenter
  private let browserTabCoordinator: BrowserTabCoordinator
  private let statusMonitor: ServerStatusPoller
  private let notificationCoordinator: NotificationCoordinator
  private let defaultsSuite: UserDefaults
  private var registeredDurationNames = Set<KeyboardShortcuts.Name>()
  private var everRegisteredDurationNames = Set<KeyboardShortcuts.Name>()
  private var cancellables = Set<AnyCancellable>()

  init(
    serverCatalog: any ServerCatalog,
    domainUnblocker: any DomainUnblocking,
    browserUnblockPresenter: BrowserDomainUnblockPresenter,
    browserTabCoordinator: BrowserTabCoordinator,
    statusMonitor: ServerStatusPoller,
    notificationCoordinator: NotificationCoordinator,
    defaultsSuite: UserDefaults = .standard
  ) {
    self.serverCatalog = serverCatalog
    self.domainUnblocker = domainUnblocker
    self.browserUnblockPresenter = browserUnblockPresenter
    self.browserTabCoordinator = browserTabCoordinator
    self.statusMonitor = statusMonitor
    self.notificationCoordinator = notificationCoordinator
    self.defaultsSuite = defaultsSuite
    registerShortcuts()
  }

  // MARK: - Registration

  private func registerShortcuts() {
    KeyboardShortcuts.onKeyDown(for: .disableIndefinitely) { [weak self] in
      Task { await self?.setBlockingOnAll(enabled: false, duration: nil) }
    }
    KeyboardShortcuts.onKeyDown(for: .disableCustom) { [weak self] in
      Task { await self?.promptCustomDurationThenSetBlocking() }
    }
    KeyboardShortcuts.onKeyDown(for: .reEnableBlocking) { [weak self] in
      Task { await self?.setBlockingOnAll(enabled: true, duration: nil) }
    }
    KeyboardShortcuts.onKeyDown(for: .unblockCurrentTab) { [weak self] in
      guard let self else { return }
      let result = self.browserTabCoordinator.requestPermissionIfNeededAndResolve()
      if case .permissionDenied(let browser, let pane) = result {
        self.presentBrowserPermissionAlert(for: browser, pane: pane)
        return
      }
      guard case .url(_, let domain) = result else {
        logger.debug("Unblock current tab shortcut: no URL available (\(String(describing: result)))")
        return
      }
      Task {
        let durations = Defaults[.unblockDurations(suite: self.defaultsSuite)]
        let selection = Defaults[.unblockCurrentTabDuration(suite: self.defaultsSuite)]
        // Repair a dangling entry reference (deleted in the Durations tab) so
        // the stored selection matches what the shortcut actually does.
        let healed = selection.healed(durations: durations)
        if healed != selection {
          Defaults[.unblockCurrentTabDuration(suite: self.defaultsSuite)] = healed
        }
        switch healed {
        case .entry, .indefinite:
          await self.unblockOnAllServers(domain: domain, duration: healed.resolve(durations: durations))
        case .custom:
          await self.promptCustomDurationThenUnblock(domain: domain)
        }
      }
    }
    KeyboardShortcuts.onKeyDown(for: .updateGravity) { [weak self] in
      Task { await self?.triggerGravityUpdate() }
    }

    registerDurationShortcuts()

    Defaults.publisher(.unblockDurations(suite: defaultsSuite))
      .receive(on: DispatchQueue.main)
      .sink { [weak self] _ in
        self?.registerDurationShortcuts()
      }
      .store(in: &cancellables)
  }

  /// Registers one handler per stored duration and resets shortcuts that
  /// were removed. Idempotent: a name is only ever registered once per
  /// process, because the KeyboardShortcuts library appends handlers and
  /// has no removal API — re-registering a name would double-fire.
  /// Entries are immutable, so a stable id always maps to the same seconds
  /// value and the original handler remains correct.
  private func registerDurationShortcuts() {
    let entries = Defaults[.unblockDurations(suite: defaultsSuite)]
    let currentNames = Set(entries.map { KeyboardShortcuts.Name.durationShortcutName(for: $0) })

    for entry in entries {
      let name = KeyboardShortcuts.Name.durationShortcutName(for: entry)
      guard !everRegisteredDurationNames.contains(name) else { continue }
      KeyboardShortcuts.onKeyDown(for: name) { [weak self] in
        Task { await self?.setBlockingOnAll(enabled: false, duration: entry.seconds) }
      }
      registeredDurationNames.insert(name)
      everRegisteredDurationNames.insert(name)
    }

    for name in registeredDurationNames.subtracting(currentNames) {
      KeyboardShortcuts.reset(name)
      registeredDurationNames.remove(name)
    }
  }

  // MARK: - Browser Permission

  /// Explains the block and offers to open the matching System Settings pane.
  private func presentBrowserPermissionAlert(for browser: Browser, pane: PermissionSettingsPane) {
    // In both panes Holeberry is the parent row, so the browser is the toggle
    // to turn on.
    let informative = """
      Holeberry only reads the domain of your current browser tab. Turn on \
      \(browser.appName) under Holeberry in Settings → Privacy & Security → \
      \(pane.displayName), then try again.
      """

    let alert = NSAlert()
    alert.messageText = "Grant Holeberry access to \(browser.appName)?"
    alert.informativeText = informative
    alert.addButton(withTitle: "Open Settings")
    alert.addButton(withTitle: "Cancel")

    // Activate first so the modal alert becomes key in a menu-bar app.
    NSApp.activate(ignoringOtherApps: true)
    guard alert.runModal() == .alertFirstButtonReturn else { return }

    if let url = pane.systemSettingsURL {
      NSWorkspace.shared.open(url)
    }
  }

  // MARK: - Blocking

  private func setBlockingOnAll(enabled: Bool, duration: TimeInterval?) async {
    let servers = serverCatalog.servers

    guard !servers.isEmpty else {
      logger.debug("Shortcut fired but no servers configured — skipping")
      return
    }

    // Preserve the action's server names if a server is renamed or removed while awaiting the result.
    let serverLabels = Dictionary(
      uniqueKeysWithValues: servers.map { ($0.id, serverCatalog.displayLabel(for: $0.id) ?? "Pi-hole") }
    )

    // Route through the same funnel as the menu so the menu-bar dot and
    // countdown pill reflect the change immediately instead of at the next
    // poll (up to 30s later). Timer management is the poller's job.
    let results = await statusMonitor.applyBlockingChange(enabled: enabled, duration: duration)
    if let firstFailure = results.first(where: { !$0.value }) {
      let label = serverLabels[firstFailure.key] ?? "Pi-hole"
      logger.warning("Shortcut setBlocking failed for \(label)")
      postErrorNotification(action: enabled ? "enable" : "disable", error: "Failed for \(label)")
    }
  }

  private func unblockOnAllServers(domain: String, duration: TimeInterval?) async {
    guard !serverCatalog.servers.isEmpty else {
      logger.debug("Unblock shortcut fired but no servers configured — skipping")
      return
    }

    await browserUnblockPresenter.run(domain: domain, duration: duration) { [weak self] in
      guard let self else { return }
      await directUnblock(domain: domain, duration: duration)
    }
  }

  /// The pre-history-check shortcut path: temp unblock, or the permanent
  /// allowlist add for an indefinite selection, with the same notifications.
  private func directUnblock(domain: String, duration: TimeInterval?) async {
    if let duration {
      do {
        let failureOrder = serverCatalog.servers.map(\.id)
        let results = await domainUnblocker.unblock(domain: domain.withoutWWWPrefix, duration: duration)
        let outcomes = try results.successfulOutcomes(failureOrder: failureOrder)
        notificationCoordinator.scheduleDomainUnblockNoOps(
          outcomes, domain: domain, labelFor: serverCatalog.displayLabel(for:)
        )
      } catch {
        logger.warning(
          """
          Shortcut unblock failed: \
          \(error.localizedDescription, privacy: .public)
          """
        )
        postErrorNotification(action: "unblock", error: error.localizedDescription)
      }
    } else {
      // Indefinite: the same non-expiring unblock the menu's "Add to
      // allowlist" action performs (allowlist add, no record, no expiry task).
      let failureOrder = serverCatalog.servers.map(\.id)
      let results = await domainUnblocker.unblock(domain: domain.withoutWWWPrefix, duration: nil)
      let outcomes = (try? results.successfulOutcomes(failureOrder: failureOrder)) ?? [:]
      notificationCoordinator.scheduleDomainUnblockNoOps(
        outcomes, domain: domain, labelFor: serverCatalog.displayLabel(for:)
      )
    }
  }

  // MARK: - Custom Duration

  private func promptCustomDurationThenSetBlocking() async {
    guard !serverCatalog.servers.isEmpty else {
      logger.debug("disableCustom shortcut fired but no servers configured — skipping")
      return
    }

    // Show DurationPickerAlert on main thread, then get the result
    let seconds = await MainActor.run { () -> TimeInterval? in
      let alert = DurationPickerAlert(
        title: "Custom Disable Time",
        message: "Choose how long to disable blocking.",
        confirmButton: "Disable"
      )
      return alert.runDurationPicker()
    }

    guard let duration = seconds else { return }
    await setBlockingOnAll(enabled: false, duration: duration)
  }

  private func promptCustomDurationThenUnblock(domain: String) async {
    guard !serverCatalog.servers.isEmpty else {
      logger.debug("Unblock current tab shortcut fired but no servers configured — skipping")
      return
    }

    // Show DurationPickerAlert on main thread, then get the result
    let seconds = await MainActor.run { () -> TimeInterval? in
      let alert = DurationPickerAlert(
        title: "Custom Unblock Duration",
        message: "Choose how long to unblock \"\(domain)\".",
        confirmButton: "Unblock"
      )
      return alert.runDurationPicker()
    }

    guard let duration = seconds else { return }
    await browserUnblockPresenter.run(domain: domain, duration: duration) { [weak self] in
      guard let self else { return }
      await directUnblock(domain: domain, duration: duration)
    }
  }

  // MARK: - Gravity

  private func triggerGravityUpdate() async {
    // No-op without a connected server that can refresh blocklists, or while an update is in flight.
    let hasConnectedRefreshCapable = serverCatalog.servers.contains {
      $0.capabilities.blocklistRefresh.isAvailable && statusMonitor.connectionStatuses[$0.id] == .connected
    }
    guard hasConnectedRefreshCapable, !statusMonitor.isGravityUpdating else { return }

    let outcomes = await statusMonitor.applyGravityUpdate()
    notificationCoordinator.scheduleGravityOutcomeNotifications(outcomes, labelFor: serverCatalog.displayLabel(for:))
  }

  // MARK: - Error Notification

  private func postErrorNotification(action: String, error: String) {
    notificationCoordinator.schedule(.shortcutError(action: action, error: error))
  }
}

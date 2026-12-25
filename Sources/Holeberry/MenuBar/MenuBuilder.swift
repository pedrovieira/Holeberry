import AppKit
import HoleberryCore

// swiftlint:disable file_length type_body_length

/// Menu-construction helper.
///
/// Receives all data and actions as parameters; returns a fully-built
/// `MainStatusBarMenu` whose items target the shared `MenuActionTarget`.
/// No dependencies on `ServerOperator`, `TimerManager`, or `SPUUpdater`.
@MainActor
struct MenuBuilder {
  /// Retained here so duration submenus keep their delegate alive.
  private let shortcutScoper = DurationShortcutScoper()

  // swiftlint:disable:next function_parameter_count function_body_length
  func buildMenu(
    actions: MenuActions,
    isTimerDisabled: Bool,
    recentBlockedProvider: @escaping () -> [BlockedDomain],
    userIP: String?,
    showAllClients: Bool,
    showPerInstanceStats: Bool,
    durations: [UnblockDurationEntry],
    isConnected: Bool,
    connectionStatuses: [UUID: ConnectionStatus],
    connectionStates: [UUID: ServerConnectionState],
    blockingStatuses: [UUID: BlockingStatus],
    gravityState: GravityMenuState,
    canCheckForUpdates: Bool,
    isUpdateSessionInProgress: Bool,
    querySummaries: [UUID: QuerySummary],
    servers: [ServerConfig],
    browserTabStatus: ResolvedBrowserTab,
    browserIcon: NSImage?
  ) -> MainStatusBarMenu {
    let target = MenuActionTarget(actions: actions)
    let menu = MainStatusBarMenu(actionTarget: target)
    let hasHealthyInstance = servers.contains { connectionStatuses[$0.id] == .connected }

    addStatusSection(
      to: menu,
      isConnected: isConnected,
      servers: servers,
      querySummaries: querySummaries,
      connectionStatuses: connectionStatuses,
      blockingStatuses: blockingStatuses,
      target: target
    )

    addInstancesSection(
      to: menu,
      connectionStatuses: connectionStatuses,
      connectionStates: connectionStates,
      blockingStatuses: blockingStatuses,
      querySummaries: querySummaries,
      servers: servers,
      showPerInstanceStats: showPerInstanceStats,
      target: target
    )

    addBlockingControls(
      to: menu,
      isTimerDisabled: isTimerDisabled,
      hasServers: !servers.isEmpty,
      hasHealthyInstance: hasHealthyInstance,
      isConnected: isConnected,
      durations: durations,
      target: target
    )

    if browserTabStatus != .disabled {
      menu.addItem(.separator())
      addBrowserTabSection(
        to: menu,
        browserStatus: browserTabStatus,
        browserIcon: browserIcon,
        durations: durations,
        isConnected: isConnected,
        hasHealthyInstance: hasHealthyInstance,
        target: target
      )
    }

    addRecentlyBlockedSection(
      to: menu,
      recentBlockedProvider: recentBlockedProvider,
      userIP: userIP,
      showAllClients: showAllClients,
      durations: durations,
      isConnected: isConnected,
      hasHealthyInstance: hasHealthyInstance,
      target: target
    )
    addGravitySection(
      to: menu,
      servers: servers,
      connectionStatuses: connectionStatuses,
      querySummaries: querySummaries,
      gravityState: gravityState,
      target: target
    )
    menu.addItem(.separator())
    addSettingsAndQuit(
      to: menu,
      canCheckForUpdates: canCheckForUpdates,
      isUpdateSessionInProgress: isUpdateSessionInProgress,
      target: target
    )

    return menu
  }

  // MARK: - Status section

  // swiftlint:disable:next function_parameter_count
  private func addStatusSection(
    to menu: NSMenu,
    isConnected: Bool,
    servers: [ServerConfig],
    querySummaries: [UUID: QuerySummary],
    connectionStatuses: [UUID: ConnectionStatus],
    blockingStatuses: [UUID: BlockingStatus],
    target: MenuActionTarget
  ) {
    if !isConnected {
      let item = NSMenuItem(title: "Disconnected", action: nil, keyEquivalent: "")
      item.isEnabled = false
      menu.addItem(item)
    } else if servers.isEmpty {
      let item = NSMenuItem(
        title: "",
        action: #selector(MenuActionTarget.openAppSettings),
        keyEquivalent: ""
      )
      item.target = target
      item.visibleImage = NSImage(
        systemSymbolName: "arrow.up.forward.square",
        accessibilityDescription: "Open Settings"
      )
      item.attributedTitle = noInstancesAttributedTitle()
      menu.addItem(item)
    } else {
      let (dotColor, statusText) = resolveStatusColor(
        connectionStatuses: connectionStatuses,
        blockingStatuses: blockingStatuses,
        servers: servers
      )
      let statusItem = NSMenuItem()
      statusItem.attributedTitle = MenuItemFactory.statusLine(
        dotColor: dotColor,
        text: statusText
      )
      statusItem.isEnabled = false
      menu.addItem(statusItem)

      let totalQueries = querySummaries.values.reduce(0) { $0 + $1.totalQueries }
      let totalBlocked = querySummaries.values.reduce(0) { $0 + $1.totalBlocked }
      let statsItem = NSMenuItem()
      statsItem.attributedTitle = MenuItemFactory.statsLine(
        totalQueries: totalQueries,
        totalBlocked: totalBlocked
      )
      statsItem.isEnabled = false
      menu.addItem(statsItem)
    }
  }

  private func resolveStatusColor(
    connectionStatuses: [UUID: ConnectionStatus],
    blockingStatuses: [UUID: BlockingStatus],
    servers: [ServerConfig]
  ) -> (dotColor: NSColor, statusText: String) {
    // 1. Any instance unreachable → red
    let allReachable = servers.allSatisfy { connectionStatuses[$0.id] == .connected }
    guard allReachable else {
      return (ServerStatusColor.offline.nsColor, "Instance Unreachable")
    }

    // 2. Check blocking state among reachable servers
    let blockingCount = servers.filter { config in
      if case .enabled = blockingStatuses[config.id] { return true }
      return false
    }.count

    let allBlocking = blockingCount == servers.count
    let noneBlocking = blockingCount == 0

    if !allBlocking && !noneBlocking {
      // 3. Instances disagree → amber
      return (ServerStatusColor.partial.nsColor, "Blocking Partially Active")
    } else if allBlocking {
      // 4. All blocking → green
      return (ServerStatusColor.healthy.nsColor, "Blocking Active")
    } else {
      // 5. All confirmed off → gray
      return (ServerStatusColor.inactive.nsColor, "Blocking Disabled")
    }
  }

  // MARK: - Instances section

  // swiftlint:disable:next function_parameter_count
  private func addInstancesSection(
    to menu: NSMenu,
    connectionStatuses: [UUID: ConnectionStatus],
    connectionStates: [UUID: ServerConnectionState],
    blockingStatuses: [UUID: BlockingStatus],
    querySummaries: [UUID: QuerySummary],
    servers: [ServerConfig],
    showPerInstanceStats: Bool,
    target: MenuActionTarget
  ) {
    guard !servers.isEmpty else { return }

    menu.addItem(.separator())

    let connectedCount = connectionStatuses.values.filter { $0 == .connected }.count
    let showStats = connectedCount >= 2 && showPerInstanceStats

    let groupItem = NSMenuItem()
    groupItem.attributedTitle = MenuItemFactory.instancesGroupLabel()
    groupItem.isEnabled = false
    menu.addItem(groupItem)

    for config in servers {
      let connected = connectionStatuses[config.id] == .connected
      let blocking = .enabled == blockingStatuses[config.id]
      let dotColor: NSColor
      if !connected {
        dotColor = ServerStatusColor.offline.nsColor
      } else if blocking {
        dotColor = ServerStatusColor.healthy.nsColor
      } else {
        dotColor = ServerStatusColor.inactive.nsColor
      }

      let item = NSMenuItem()
      if showStats, let summary = querySummaries[config.id] {
        item.attributedTitle = MenuItemFactory.instanceLineWithStats(
          dotColor: dotColor,
          icon: config.icon,
          label: config.label ?? config.url,
          totalQueries: summary.totalQueries,
          totalBlocked: summary.totalBlocked
        )
      } else {
        item.attributedTitle = MenuItemFactory.instanceLine(
          dotColor: dotColor,
          icon: config.icon,
          label: config.label ?? config.url
        )
      }
      item.isEnabled = false
      menu.addItem(item)

      if let issue = CertificateIssue(config: config, state: connectionStates[config.id]) {
        let issueItem = NSMenuItem(
          title: issue.menuBarActionTitle,
          action: #selector(MenuActionTarget.openAppSettings),
          keyEquivalent: ""
        )
        issueItem.target = target
        issueItem.visibleImage = NSImage(
          systemSymbolName: "lock.trianglebadge.exclamationmark",
          accessibilityDescription: issue.cardSubtitle
        )
        menu.addItem(issueItem)
      }
    }
  }

  // MARK: - Blocking controls

  // swiftlint:disable:next function_parameter_count
  private func addBlockingControls(
    to menu: NSMenu,
    isTimerDisabled: Bool,
    hasServers: Bool,
    hasHealthyInstance: Bool,
    isConnected: Bool,
    durations: [UnblockDurationEntry],
    target: MenuActionTarget
  ) {
    menu.addItem(.separator())

    if isTimerDisabled {
      let item = NSMenuItem(
        title: "Re-Enable Blocking",
        action: #selector(MenuActionTarget.reEnableBlocking),
        keyEquivalent: ""
      )
      item.target = target
      item.isEnabled = isConnected && hasServers && hasHealthyInstance
      menu.addItem(item)
    } else {
      let submenu = makeManuallyEnabledMenu()
      submenu.delegate = shortcutScoper

      for entry in durations {
        addDisableDurationItem(
          to: submenu,
          duration: entry.seconds,
          title: UnblockDurationFormatter.string(from: entry.seconds),
          target: target
        )
      }

      submenu.addItem(.separator())

      addDisableDurationItem(
        to: submenu,
        duration: nil,
        title: "Indefinitely",
        target: target
      )

      let customItem = NSMenuItem(
        title: "Custom...",
        action: #selector(MenuActionTarget.disableCustomDuration),
        keyEquivalent: ""
      )
      customItem.target = target
      submenu.addItem(customItem)

      for item in submenu.items {
        item.isEnabled = isConnected && hasHealthyInstance
      }

      let menuItem = NSMenuItem(title: "Disable Blocking", action: nil, keyEquivalent: "")
      menuItem.submenu = submenu
      menuItem.isEnabled = isConnected && hasServers && hasHealthyInstance
      menu.addItem(menuItem)
    }
  }

  // MARK: - Gravity section

  // swiftlint:disable:next function_parameter_count
  private func addGravitySection(
    to menu: NSMenu,
    servers: [ServerConfig],
    connectionStatuses: [UUID: ConnectionStatus],
    querySummaries: [UUID: QuerySummary],
    gravityState: GravityMenuState,
    target: MenuActionTarget
  ) {
    let refreshCapableServers = servers.filter { $0.capabilities.blocklistRefresh.isAvailable }

    switch gravityState {
    case .hidden:
      return

    case .noUpdateCapableInstances:
      menu.addItem(.separator())
      menu.addItem(
        makeGravityLastUpdatedItem(
          servers: servers,
          connectionStatuses: connectionStatuses,
          querySummaries: querySummaries
        )
      )

    case .updating:
      menu.addItem(.separator())
      menu.addItem(makeGravityUpdatingItem())

    case .ready(let completedAt):
      guard !refreshCapableServers.isEmpty else { return }

      menu.addItem(.separator())

      let connectedRefreshCapable = refreshCapableServers.filter { connectionStatuses[$0.id] == .connected }
      let hasConnectedRefreshCapable = !connectedRefreshCapable.isEmpty
      // Show the stalest server: the oldest "last updated" date = the max age.
      // Pi-hole stamps `last_update` mid-run, so it lags the actual completion.
      // Clamp to the app-observed completion time when it's newer.
      let maxAge =
        connectedRefreshCapable
        .compactMap { server -> Date? in
          guard let serverDate = querySummaries[server.id]?.gravityLastUpdated else { return nil }
          guard let appCompletedAt = completedAt[server.id] else { return serverDate }
          return max(serverDate, appCompletedAt)
        }
        .min()

      let item = NSMenuItem(
        title: "Update Gravity",
        action: #selector(MenuActionTarget.triggerGravityUpdate),
        keyEquivalent: ""
      )
      item.target = target
      item.isEnabled = hasConnectedRefreshCapable
      item.setAccessibilityLabel("Update gravity filter lists")
      if let maxAge {
        item.attributedTitle = gravityAttributedTitle(maxAge: maxAge, showAtMost: connectedRefreshCapable.count > 1)
      }
      menu.addItem(item)
    }
  }

  /// Disabled row with a spinner while a gravity update is in flight.
  private func makeGravityUpdatingItem() -> NSMenuItem {
    let item = NSMenuItem(title: "", action: nil, keyEquivalent: "")
    item.isEnabled = false
    item.setAccessibilityLabel("Updating gravity")

    // Match AppKit's menu columns: item images start at x=18, titles at x=37.5.
    // (Measured on macOS 26; older systems can differ a little.)
    let view = NSView(frame: NSRect(x: 0, y: 0, width: 200, height: 24))
    let spinner = NSProgressIndicator()
    spinner.style = .spinning
    spinner.controlSize = .small
    spinner.isDisplayedWhenStopped = false
    spinner.usesThreadedAnimation = true
    spinner.startAnimation(nil)

    let label = NSTextField(labelWithString: "Updating Gravity…")
    label.font = NSFont.systemFont(ofSize: NSFont.systemFontSize)
    label.textColor = .disabledControlTextColor

    for subview in [spinner, label] {
      subview.translatesAutoresizingMaskIntoConstraints = false
      view.addSubview(subview)
    }
    NSLayoutConstraint.activate([
      spinner.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 18),
      spinner.centerYAnchor.constraint(equalTo: view.centerYAnchor),
      spinner.widthAnchor.constraint(equalToConstant: 16),
      spinner.heightAnchor.constraint(equalToConstant: 16),
      label.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 37.5),
      label.trailingAnchor.constraint(lessThanOrEqualTo: view.trailingAnchor, constant: -6),
      label.centerYAnchor.constraint(equalTo: view.centerYAnchor)
    ])
    item.view = view
    return item
  }

  /// Disabled row for instances that can't trigger a gravity update via
  /// their API; show when gravity was last updated instead.
  private func makeGravityLastUpdatedItem(
    servers: [ServerConfig],
    connectionStatuses: [UUID: ConnectionStatus],
    querySummaries: [UUID: QuerySummary]
  ) -> NSMenuItem {
    let connected = servers.filter { connectionStatuses[$0.id] == .connected }
    // Show the stalest server: the oldest "last updated" date = the max age.
    let stalestDate = connected.compactMap { querySummaries[$0.id]?.gravityLastUpdated }.min()

    let item = NSMenuItem(title: "", action: nil, keyEquivalent: "")
    item.isEnabled = false
    item.title = gravityLastUpdatedTitle(maxAge: stalestDate, showAtMost: connected.count > 1)
    item.setAccessibilityLabel("Gravity last updated")
    return item
  }

  /// "Gravity last updated <relative> ago"; "at most" for several servers,
  /// never for "a few moments ago"; "unknown" when no timestamp is available.
  private func gravityLastUpdatedTitle(maxAge: Date?, showAtMost: Bool) -> String {
    guard let maxAge else { return "Gravity last updated: unknown" }
    return "Gravity last updated \(gravityRelativeText(maxAge: maxAge, showAtMost: showAtMost))"
  }

  /// "Update Gravity" over "Gravity updated <relative> ago"; "at most" for
  /// several servers, never for "a few moments ago".
  private func gravityAttributedTitle(maxAge: Date, showAtMost: Bool) -> NSAttributedString {
    let result = NSMutableAttributedString()
    result.append(
      NSAttributedString(
        string: "Update Gravity",
        attributes: [
          .font: NSFont.systemFont(ofSize: NSFont.systemFontSize),
          .foregroundColor: NSColor.labelColor
        ]
      )
    )
    result.append(NSAttributedString(string: "\n"))
    result.append(
      NSAttributedString(
        string: "Updated \(gravityRelativeText(maxAge: maxAge, showAtMost: showAtMost))",
        attributes: [
          .font: NSFont.systemFont(ofSize: NSFont.smallSystemFontSize),
          .foregroundColor: NSColor.secondaryLabelColor
        ]
      )
    )
    return result
  }

  /// "a few moments ago" until the next poll lands; "at most " only for
  /// several servers, never alongside "a few moments ago".
  private func gravityRelativeText(maxAge: Date, showAtMost: Bool) -> String {
    let now = Date()
    let isMomentsAgo = now.timeIntervalSince(maxAge) < RelativeAgeFormatter.momentsThreshold
    let relative = RelativeAgeFormatter(style: .standardWithMoments).string(since: maxAge, relativeTo: now)
    let prefix = isMomentsAgo ? "" : (showAtMost ? "at most " : "")
    return "\(prefix)\(relative)"
  }

  private func addDisableDurationItem(
    to menu: NSMenu,
    duration: TimeInterval?,
    title: String,
    target: MenuActionTarget
  ) {
    let item = NSMenuItem(
      title: title,
      action: #selector(MenuActionTarget.toggleDisableBlocking),
      keyEquivalent: ""
    )
    item.target = target
    // nil representedObject = indefinitely (handled by toggleDisableBlocking)
    item.representedObject = duration as Any?
    menu.addItem(item)
  }

  // MARK: - Recently blocked section

  // swiftlint:disable:next function_parameter_count
  private func addRecentlyBlockedSection(
    to menu: NSMenu,
    recentBlockedProvider: @escaping () -> [BlockedDomain],
    userIP: String?,
    showAllClients: Bool,
    durations: [UnblockDurationEntry],
    isConnected: Bool,
    hasHealthyInstance: Bool,
    target: MenuActionTarget
  ) {
    menu.addItem(.separator())

    // Capture `self` and `target` strongly — `self` (MenuBuilder) is used once
    // to build the closure that `RecentlyBlockedMenu` stores for its lifetime.
    let submenu = RecentlyBlockedMenu(
      fetchBlocked: recentBlockedProvider,
      userIP: userIP,
      showAllClients: showAllClients
    ) { [self, target, durations] domain in
      self.buildDurationSubmenu(for: domain, source: .recentlyBlocked, durations: durations, target: target)
    }

    let item = NSMenuItem(title: "Recently Blocked...", action: nil, keyEquivalent: "")
    item.submenu = submenu
    item.isEnabled = isConnected && hasHealthyInstance
    item.setAccessibilityLabel("Recently blocked domains")
    menu.addItem(item)
  }

  // MARK: - Duration submenu (shared for browser tab + recently blocked)

  private func buildDurationSubmenu(
    for domain: String,
    source: DomainActionSource,
    durations: [UnblockDurationEntry],
    target: MenuActionTarget
  ) -> NSMenu {
    let submenu = makeManuallyEnabledMenu()
    submenu.delegate = shortcutScoper

    for entry in durations {
      addDurationItem(
        to: submenu,
        action: DomainMenuAction(domain: domain, duration: entry.seconds, source: source),
        title: UnblockDurationFormatter.string(from: entry.seconds),
        target: target
      )
    }

    submenu.addItem(.separator())

    let allowlistItem = NSMenuItem(
      title: "Add to allowlist",
      action: #selector(MenuActionTarget.addToAllowlistAction),
      keyEquivalent: ""
    )
    allowlistItem.target = target
    allowlistItem.representedObject = DomainMenuAction(domain: domain, duration: nil, source: source)
    submenu.addItem(allowlistItem)

    let customItem = NSMenuItem(
      title: "Custom...",
      action: #selector(MenuActionTarget.disableURLWithCustomTime),
      keyEquivalent: ""
    )
    customItem.target = target
    customItem.representedObject = DomainMenuAction(domain: domain, duration: nil, source: source)
    submenu.addItem(customItem)

    return submenu
  }

  private func addDurationItem(
    to menu: NSMenu,
    action: DomainMenuAction,
    title: String,
    target: MenuActionTarget
  ) {
    let item = NSMenuItem(
      title: title,
      action: #selector(MenuActionTarget.disableURLDurationAction),
      keyEquivalent: ""
    )
    item.target = target
    item.representedObject = action
    menu.addItem(item)
  }

  // MARK: - Browser tab section

  // swiftlint:disable:next function_parameter_count
  private func addBrowserTabSection(
    to menu: NSMenu,
    browserStatus: ResolvedBrowserTab,
    browserIcon: NSImage?,
    durations: [UnblockDurationEntry],
    isConnected: Bool,
    hasHealthyInstance: Bool,
    target: MenuActionTarget
  ) {
    switch browserStatus {
    case .disabled:
      return

    case .noBrowser:
      let item = NSMenuItem(title: "No browser detected", action: nil, keyEquivalent: "")
      item.isEnabled = false
      item.visibleImage = browserIcon
      menu.addItem(item)

    case .permissionDenied(let browser, let pane):
      let item = NSMenuItem(
        title: "\(browser.appName) Permission Denied. Enable Permission…",
        action: #selector(MenuActionTarget.openBrowserPermissionSettingsAction),
        keyEquivalent: ""
      )
      item.target = target
      item.isEnabled = true
      item.visibleImage = browserIcon
      item.representedObject = pane
      menu.addItem(item)

    case .permissionNeeded(let browser):
      let item = NSMenuItem(
        title: "\(browser.appName) Detected. Enable Permission…",
        action: #selector(MenuActionTarget.enableBrowserPermissionAction),
        keyEquivalent: ""
      )
      item.target = target
      item.isEnabled = true
      item.visibleImage = browserIcon
      item.representedObject = browser
      menu.addItem(item)

    case .noURL:
      let item = NSMenuItem(title: "Could not get tab URL", action: nil, keyEquivalent: "")
      item.isEnabled = false
      item.visibleImage = browserIcon
      menu.addItem(item)

    case .url(_, let domain):
      let item = NSMenuItem(
        title: "Unblock \(domain.withoutWWW)",
        action: nil,
        keyEquivalent: ""
      )
      item.isEnabled = isConnected && hasHealthyInstance
      item.visibleImage = browserIcon
      item.submenu = buildDurationSubmenu(for: domain, source: .browserTab, durations: durations, target: target)
      menu.addItem(item)
    }
  }

  // MARK: - Settings / Quit

  private func addSettingsAndQuit(
    to menu: NSMenu,
    canCheckForUpdates: Bool,
    isUpdateSessionInProgress: Bool,
    target: MenuActionTarget
  ) {
    let settingsItem = NSMenuItem(
      title: "Settings…",
      action: #selector(MenuActionTarget.openAppSettings),
      keyEquivalent: ","
    )
    settingsItem.target = target
    menu.addItem(settingsItem)

    // An updater that failed to start cannot check and has no session, so
    // only claim it is checking when both conditions hold.
    let checkForUpdatesTitle =
      !canCheckForUpdates && isUpdateSessionInProgress
      ? "Checking for Updates…"
      : "Check for Updates…"
    let checkForUpdatesItem = NSMenuItem(
      title: checkForUpdatesTitle,
      action: #selector(MenuActionTarget.checkForUpdates),
      keyEquivalent: ""
    )
    checkForUpdatesItem.target = target
    checkForUpdatesItem.isEnabled = canCheckForUpdates
    menu.addItem(checkForUpdatesItem)

    let quitItem = NSMenuItem(
      title: "Quit",
      action: #selector(NSApplication.terminate(_:)),
      keyEquivalent: "q"
    )
    menu.addItem(quitItem)
  }

  // MARK: - Helpers

  /// Menu with manual enablement (matches `MainStatusBarMenu`).
  private func makeManuallyEnabledMenu() -> NSMenu {
    let menu = NSMenu()
    menu.autoenablesItems = false
    return menu
  }

  /// Builds a two-line attributed title: icon + "No instances configured" / "Configure in Settings…" below.
  private func noInstancesAttributedTitle() -> NSAttributedString {
    let result = NSMutableAttributedString()

    let titleAttr: [NSAttributedString.Key: Any] = [
      .font: NSFont.systemFont(ofSize: NSFont.systemFontSize),
      .foregroundColor: NSColor.labelColor
    ]
    result.append(NSAttributedString(string: "No instances configured", attributes: titleAttr))

    result.append(NSAttributedString(string: "\n"))

    let subtitleAttr: [NSAttributedString.Key: Any] = [
      .font: NSFont.systemFont(ofSize: NSFont.smallSystemFontSize),
      .foregroundColor: NSColor.secondaryLabelColor
    ]
    result.append(NSAttributedString(string: "Configure in Settings…", attributes: subtitleAttr))

    return result
  }
}

import AppKit
import HoleberryCore

/// Builder for `MenuBuilder.buildMenu` inputs. The defaults are one connected v6 server
/// with blocking enabled and no browser tab.
@MainActor
struct MenuFixture {
  static let homeID = UUID(uuidString: "00000000-0000-4000-8000-0000000000A1")!
  static let officeID = UUID(uuidString: "00000000-0000-4000-8000-0000000000B2")!

  static let home = ServerConfig(id: homeID, label: "Home", url: "http://pi.hole", version: .v6)
  static let office = ServerConfig(id: officeID, label: "Office", url: "http://office.pihole", version: .v5)

  /// A stable age far from a relative-time boundary, so the menu text stays `2 hr. ago`.
  static var twoHoursAgo: Date { Date().addingTimeInterval(-(2 * 3600 + 300)) }

  var actions = MenuFixture.makeActions()
  var isTimerDisabled = false
  var recentBlocked: [BlockedDomain] = []
  /// Overrides `recentBlocked` when a test needs the provider to return new data on each open.
  var recentBlockedProvider: (() -> [BlockedDomain])?
  var userIP: String?
  var showAllClients = false
  var showPerInstanceStats = true
  var durations = UnblockDurationEntry.defaultEntries
  var isConnected = true
  var connectionStatuses: [UUID: ConnectionStatus] = [MenuFixture.homeID: .connected]
  var connectionStates: [UUID: ServerConnectionState] = [:]
  var blockingStatuses: [UUID: BlockingStatus] = [MenuFixture.homeID: .enabled]
  var gravityState: GravityMenuState = .ready(completedAt: [:])
  var canCheckForUpdates = true
  var isUpdateSessionInProgress = false
  var querySummaries: [UUID: QuerySummary] = [
    MenuFixture.homeID: QuerySummary(
      totalQueries: 1_000,
      totalBlocked: 250,
      gravityLastUpdated: MenuFixture.twoHoursAgo
    )
  ]
  var servers: [ServerConfig] = [MenuFixture.home]
  var browserTabStatus: ResolvedBrowserTab = .disabled
  var browserIcon: NSImage?
  var builder = MenuBuilder()

  func buildMenu() -> MainStatusBarMenu {
    builder.buildMenu(
      actions: actions,
      isTimerDisabled: isTimerDisabled,
      recentBlockedProvider: recentBlockedProvider ?? { recentBlocked },
      userIP: userIP,
      showAllClients: showAllClients,
      showPerInstanceStats: showPerInstanceStats,
      durations: durations,
      isConnected: isConnected,
      connectionStatuses: connectionStatuses,
      connectionStates: connectionStates,
      blockingStatuses: blockingStatuses,
      gravityState: gravityState,
      canCheckForUpdates: canCheckForUpdates,
      isUpdateSessionInProgress: isUpdateSessionInProgress,
      querySummaries: querySummaries,
      servers: servers,
      browserTabStatus: browserTabStatus,
      browserIcon: browserIcon
    )
  }

  static func makeActions() -> MenuActions {
    MenuActions(
      openAppSettings: {},
      checkForUpdates: {},
      disableBlocking: { _ in },
      reEnableBlocking: {},
      triggerGravityUpdate: {},
      disableURL: { _, _, _ in },
      addToAllowlist: { _, _ in },
      enableBrowserPermission: {},
      openBrowserPermissionSettings: { _ in }
    )
  }
}

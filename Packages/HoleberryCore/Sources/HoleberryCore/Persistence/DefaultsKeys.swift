import Defaults
import Foundation

// MARK: - Defaults Keys
//
// All persistent storage keys in one place. Usage:
//   Defaults[.servers()]              // get/set [ServerConfig]
//   Defaults[.servers(suite:)]        // with custom suite
//   @Default(.launchAtLogin()) var launchAtLogin: Bool
//
// These replace all direct UserDefaults access and @AppStorage usage.
// Defaults handles Codable types automatically.
//
// Capture persisted values here; decode in `PersistedStartupValue.swift`.

extension Defaults.Keys {
  /// List of configured Pi-hole instances.
  public static func servers(suite: UserDefaults = .standard) -> Defaults.Key<[ServerConfig]> {
    Defaults.Key<[ServerConfig]>("servers", default: [], suite: suite)
  }

  /// Whether the app should launch at login.
  public static func launchAtLogin(suite: UserDefaults = .standard) -> Defaults.Key<Bool> {
    Defaults.Key<Bool>("launchAtLogin", default: false, suite: suite)
  }

  /// Whether browser tab URL unblocking is enabled (on by default).
  public static func browserTabUnblockEnabled(suite: UserDefaults = .standard) -> Defaults.Key<Bool> {
    Defaults.Key<Bool>("browserTabUnblockEnabled", default: true, suite: suite)
  }

  /// Whether a browser tab unblock first checks recent Pi-hole queries from this Mac
  /// and warns when the site is not blocked (on by default).
  public static func checkQueryHistoryBeforeUnblock(suite: UserDefaults = .standard) -> Defaults.Key<Bool> {
    Defaults.Key<Bool>("checkQueryHistoryBeforeUnblock", default: true, suite: suite)
  }

  /// Whether to show recently blocked domains for all network clients (off by default).
  public static func showAllClientsRecentBlocked(suite: UserDefaults = .standard) -> Defaults.Key<Bool> {
    Defaults.Key<Bool>("showAllClientsRecentBlocked", default: false, suite: suite)
  }

  /// Whether the main menu shows each instance's queries/blocked stats subtitle
  /// (on by default). Only visible when 2 instances are connected.
  public static func showPerInstanceStats(suite: UserDefaults = .standard) -> Defaults.Key<Bool> {
    Defaults.Key<Bool>("showPerInstanceStats", default: true, suite: suite)
  }

  /// Whether the main menu shows the Gravity update item (on by default).
  public static func showGravityMenuItem(suite: UserDefaults = .standard) -> Defaults.Key<Bool> {
    Defaults.Key<Bool>("showGravityMenuItem", default: true, suite: suite)
  }

  /// Whether to notify when a temporary unblock ends on its own (on by default).
  /// Never fires when the user re-enables blocking manually.
  public static func notifyWhenUnblockEnds(suite: UserDefaults = .standard) -> Defaults.Key<Bool> {
    Defaults.Key<Bool>("notifyWhenUnblockEnds", default: true, suite: suite)
  }

  /// Whether to notify when a temporary unblock for a specific domain ends on
  /// its own (on by default). Applies to domain unblocks from the Recently
  /// Blocked menu and the browser tab.
  public static func notifyWhenDomainUnblockEnds(suite: UserDefaults = .standard) -> Defaults.Key<Bool> {
    Defaults.Key<Bool>("notifyWhenDomainUnblockEnds", default: true, suite: suite)
  }

  /// Whether to notify when an in-app gravity update completes (on by default).
  /// Failure notifications are always shown.
  public static func notifyGravityUpdateCompleted(suite: UserDefaults = .standard) -> Defaults.Key<Bool> {
    Defaults.Key<Bool>("notifyGravityUpdateCompleted", default: true, suite: suite)
  }

  /// Ordered list of numeric unblock durations shown in the duration menus.
  public static func unblockDurations(
    suite: UserDefaults = .standard
  ) -> Defaults.Key<[UnblockDurationEntry]> {
    Defaults.Key<[UnblockDurationEntry]>(
      "unblockDurations",
      default: UnblockDurationEntry.defaultEntries,
      suite: suite
    )
  }

  /// What the "Unblock Current Tab" global shortcut should do when it fires.
  /// Defaults to the stable 5-minute entry; resolves to indefinite if that
  /// entry is ever removed from the durations list.
  public static func unblockCurrentTabDuration(
    suite: UserDefaults = .standard
  ) -> Defaults.Key<UnblockCurrentTabDurationSelection> {
    Defaults.Key<UnblockCurrentTabDurationSelection>(
      "unblockCurrentTabDuration",
      default: .entry(UnblockDurationEntry.default5mID),
      suite: suite
    )
  }

  /// Returns a per-server key for temp-unblock records.
  public static func tempUnblocks(
    for serverID: UUID, suite: UserDefaults = .standard
  ) -> Defaults.Key<[TempUnblockRecord]> {
    Defaults.Key<[TempUnblockRecord]>("tempUnblocks-\(serverID.uuidString)", default: [], suite: suite)
  }

  /// The cadence for automatic gravity updates (off by default: `.never`).
  public static func gravityUpdateCadence(
    suite: UserDefaults = .standard
  ) -> Defaults.Key<GravityUpdateCadence> {
    Defaults.Key<GravityUpdateCadence>("gravityUpdateCadence", default: .never, suite: suite)
  }

  /// When the next automatic gravity update is due; nil = not scheduled.
  public static func gravityUpdateNextDue(
    suite: UserDefaults = .standard
  ) -> Defaults.Key<Date?> {
    Defaults.Key<Date?>("gravityUpdateNextDue", default: nil, suite: suite)
  }

  /// Verified App Group migration version. Zero means pending.
  public static func sharedStorageMigrationVersion(
    suite: UserDefaults = .standard
  ) -> Defaults.Key<Int> {
    Defaults.Key<Int>("sharedStorageMigrationVersion", default: 0, suite: suite)
  }

  /// App-local record of prior shared storage activation.
  public static func sharedStorageActivatedVersion(
    suite: UserDefaults = .standard
  ) -> Defaults.Key<Int> {
    Defaults.Key<Int>("sharedStorageActivatedVersion", default: 0, suite: suite)
  }

  /// Whether the `holeberry` command can access Holeberry (off by default).
  public static func agentAccessEnabled(suite: UserDefaults = .standard) -> Defaults.Key<Bool> {
    Defaults.Key<Bool>("agentAccessEnabled", default: false, suite: suite)
  }

  /// What the `holeberry` command may do when access is on (read only by default).
  public static func agentAccessLevel(
    suite: UserDefaults = .standard
  ) -> Defaults.Key<AgentAccessLevel> {
    Defaults.Key<AgentAccessLevel>("agentAccessLevel", default: .readOnly, suite: suite)
  }

  /// Whether the `holeberry` command may pause and resume blocking (on by default).
  public static func agentAllowsBlockingChanges(
    suite: UserDefaults = .standard
  ) -> Defaults.Key<Bool> {
    Defaults.Key<Bool>("agentAllowsBlockingChanges", default: true, suite: suite)
  }

  /// Whether the `holeberry` command may unblock domains (on by default).
  public static func agentAllowsDomainUnblocks(
    suite: UserDefaults = .standard
  ) -> Defaults.Key<Bool> {
    Defaults.Key<Bool>("agentAllowsDomainUnblocks", default: true, suite: suite)
  }

  /// Whether the `holeberry` command may start Gravity updates (on by default).
  public static func agentAllowsGravityUpdates(
    suite: UserDefaults = .standard
  ) -> Defaults.Key<Bool> {
    Defaults.Key<Bool>("agentAllowsGravityUpdates", default: true, suite: suite)
  }
}

public enum DefaultsSuiteError: Error, Equatable {
  case unavailableGroupSuite(String)
}

extension UserDefaults {
  /// Opens the registered App Group suite. Never falls back to `.standard`.
  public static func sharedStorageSuite(appGroupIdentifier: String) throws -> UserDefaults {
    guard let suite = UserDefaults(suiteName: appGroupIdentifier) else {
      throw DefaultsSuiteError.unavailableGroupSuite(appGroupIdentifier)
    }
    return suite
  }

  /// Captures one snapshot for related reads, excluding registered defaults and launch arguments.
  func capturedPersistentDomain(named suiteName: String) -> [String: Any] {
    persistentDomain(forName: suiteName) ?? [:]
  }
}

import AppKit
import HoleberryCore
import Testing

@MainActor
@Suite("MenuBuilder certificate items")
struct MenuBuilderCertificateTests {
  private func makeActions(openAppSettings: @escaping () -> Void = {}) -> MenuActions {
    MenuActions(
      openAppSettings: openAppSettings,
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

  private func makeMenu(
    actions: MenuActions,
    servers: [ServerConfig],
    connectionStates: [UUID: ServerConnectionState]
  ) -> NSMenu {
    MenuBuilder().buildMenu(
      actions: actions,
      isTimerDisabled: false,
      recentBlockedProvider: { [] },
      userIP: nil,
      showAllClients: false,
      showPerInstanceStats: false,
      durations: [],
      isConnected: true,
      connectionStatuses: Dictionary(
        uniqueKeysWithValues: servers.map { ($0.id, ConnectionStatus.disconnected) }
      ),
      connectionStates: connectionStates,
      blockingStatuses: [:],
      gravityState: .hidden,
      canCheckForUpdates: true,
      isUpdateSessionInProgress: false,
      querySummaries: [:],
      servers: servers,
      browserTabStatus: .disabled,
      browserIcon: nil
    )
  }

  @Test("A pinned rejection adds the certificate-changed item")
  func pinnedRejectionAddsCertificateChangedItem() throws {
    let id = UUID()
    let server = ServerConfig(
      id: id,
      label: "Pi",
      url: "https://pi.local",
      version: .v6,
      trust: .pinned(sha256: "abc")
    )
    var openedSettings = false

    let menu = makeMenu(
      actions: makeActions { openedSettings = true },
      servers: [server],
      connectionStates: [id: .certificateRejected(lastSeen: nil)]
    )

    let item = try #require(menu.items.first { $0.title == "Certificate Changed — Open Settings…" })
    #expect(item.isEnabled)
    #expect(item.action == #selector(MenuActionTarget.openAppSettings))
    let target = try #require(item.target as? MenuActionTarget)
    let settingsItem = try #require(menu.items.first { $0.title == "Settings…" })
    #expect(item.target === settingsItem.target, "the item targets the menu's action target")

    target.openAppSettings(item)
    #expect(openedSettings, "the action opens Settings")
  }

  @Test("An HTTP rejection adds the use-HTTPS item")
  func httpRejectionAddsUseHTTPSItem() throws {
    let id = UUID()
    let server = ServerConfig(
      id: id,
      label: "Pi",
      url: "http://pi.local",
      version: .v6
    )

    let menu = makeMenu(
      actions: makeActions(),
      servers: [server],
      connectionStates: [id: .certificateRejected(lastSeen: nil)]
    )

    let item = try #require(menu.items.first { $0.title == "Use HTTPS — Open Settings…" })
    #expect(item.isEnabled)
    #expect(item.action == #selector(MenuActionTarget.openAppSettings))
    #expect(item.target is MenuActionTarget)
  }
}

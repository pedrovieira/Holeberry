import AppKit
import HoleberryCore
import Testing

@MainActor
@Suite("MenuBuilder certificate items")
struct MenuBuilderCertificateTests {
  private func makeActions() -> MenuActions {
    MenuActions(
      openAppSettings: {},
      checkForUpdates: {},
      disableBlocking: { _ in },
      reEnableBlocking: {},
      triggerGravityUpdate: {},
      disableURL: { _, _ in },
      addToAllowlist: { _ in },
      enableBrowserPermission: {},
      openBrowserPermissionSettings: { _ in }
    )
  }

  private func makeMenu(
    servers: [ServerConfig],
    connectionStates: [UUID: ServerConnectionState]
  ) -> NSMenu {
    MenuBuilder().buildMenu(
      actions: makeActions(),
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
      querySummaries: [:],
      servers: servers,
      browserTabStatus: .disabled,
      browserIcon: nil
    )
  }

  @Test("A pinned rejection adds the certificate-changed item")
  func pinnedRejectionAddsCertificateChangedItem() {
    let id = UUID()
    let server = ServerConfig(
      id: id,
      label: "Pi",
      url: "https://pi.local",
      version: .v6,
      trust: .pinned(sha256: "abc")
    )

    let menu = makeMenu(
      servers: [server],
      connectionStates: [id: .certificateRejected(lastSeen: nil)]
    )

    #expect(menu.items.contains { $0.title == "Certificate Changed — Open Settings…" })
  }

  @Test("An HTTP rejection adds the use-HTTPS item")
  func httpRejectionAddsUseHTTPSItem() {
    let id = UUID()
    let server = ServerConfig(
      id: id,
      label: "Pi",
      url: "http://pi.local",
      version: .v6
    )

    let menu = makeMenu(
      servers: [server],
      connectionStates: [id: .certificateRejected(lastSeen: nil)]
    )

    #expect(menu.items.contains { $0.title == "Use HTTPS — Open Settings…" })
  }
}

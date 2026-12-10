import AppKit
import HoleberryCore
import Testing

@MainActor
@Suite("MenuBuilder browser unblock row")
struct MenuBuilderBrowserUnblockTests {
  private func makeActions() -> MenuActions {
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

  private func makeMenu(isConnected: Bool, status: ConnectionStatus) -> NSMenu {
    let server = ServerConfig(
      id: UUID(),
      label: "Pi",
      url: "http://pi.local",
      version: .v6
    )

    return MenuBuilder().buildMenu(
      actions: makeActions(),
      isTimerDisabled: false,
      recentBlockedProvider: { [] },
      userIP: nil,
      showAllClients: false,
      showPerInstanceStats: false,
      durations: [],
      isConnected: isConnected,
      connectionStatuses: [server.id: status],
      connectionStates: [:],
      blockingStatuses: [:],
      gravityState: .hidden,
      querySummaries: [:],
      servers: [server],
      browserTabStatus: .url(.safari, "example.com"),
      browserIcon: nil
    )
  }

  @Test("Disconnected with a stale healthy status disables the unblock row")
  func disconnectedWithHealthyStatusDisablesUnblockRow() throws {
    let menu = makeMenu(isConnected: false, status: .connected)

    let item = try #require(menu.items.first { $0.title == "Unblock example.com" })
    #expect(item.isEnabled == false)
  }

  @Test("Connected with a healthy status enables the unblock row")
  func connectedWithHealthyStatusEnablesUnblockRow() throws {
    let menu = makeMenu(isConnected: true, status: .connected)

    let item = try #require(menu.items.first { $0.title == "Unblock example.com" })
    #expect(item.isEnabled == true)
  }

  @Test("Connected with a disconnected status disables the unblock row")
  func connectedWithDisconnectedStatusDisablesUnblockRow() throws {
    let menu = makeMenu(isConnected: true, status: .disconnected)

    let item = try #require(menu.items.first { $0.title == "Unblock example.com" })
    #expect(item.isEnabled == false)
  }
}

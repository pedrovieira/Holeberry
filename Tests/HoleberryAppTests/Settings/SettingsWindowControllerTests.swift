import AppKit
import Defaults
import HoleberryCore
import HoleberryCoreTestSupport
import SwiftUI
import Testing

@MainActor
@Suite("Settings window controller")
struct SettingsWindowControllerTests {
  private func makeController() -> SettingsWindowController {
    let suite = TestDefaults.makeSuite()
    let center = MockUserNotificationCenter()
    let coordinator = makeNotificationCoordinator(center: center, defaultsSuite: suite)
    let poller = ServerStatusPoller(
      serverOperator: MockServerOperator(),
      networkInterface: MockLocalIPAddressResolver(),
      reachability: MockNetworkReachabilityMonitor(),
      pollingInterval: 3600,
      defaultsSuite: suite,
      scheduler: MockPollScheduler(),
      timerManager: TimerManager(),
      gravityUpdater: MockGravityUpdater()
    )
    let discoveryService = PiholeDiscoveryService(
      networkInterface: MockLocalIPAddressResolver(),
      dnsServerResolver: MockEffectiveDNSServerResolver()
    )
    return SettingsWindowController(
      serverLifecycle: MockServerLifecycleManaging(),
      updater: nil,
      discoveryService: discoveryService,
      statusPoller: poller,
      notificationCoordinator: coordinator,
      startupStatus: .shared,
      defaultsSuite: suite
    )
  }

  @Test("init configures the window lazily, without content")
  func windowSetup() throws {
    let controller = makeController()
    let window = try #require(controller.window)

    #expect(window.title == "Settings")
    #expect(window.identifier?.rawValue == "Settings")
    #expect(window.frameAutosaveName == "Settings")
    #expect(window.delegate === controller)
    #expect(!(window.contentView is NSHostingView<SettingsView>))
  }
}

@MainActor
@Suite("Settings view")
struct SettingsViewTests {
  @Test func openingAndFocusingSettingsNeverChangesTheLoginItem() async {
    let suite = TestDefaults.makeSuite()
    Defaults[.launchAtLogin(suite: suite)] = true
    let loginItemService = MockLoginItemService()
    loginItemService.statusStub = .requiresApproval
    let coordinator = makeNotificationCoordinator(
      center: MockUserNotificationCenter(),
      defaultsSuite: suite
    )
    let poller = ServerStatusPoller(
      serverOperator: MockServerOperator(),
      networkInterface: MockLocalIPAddressResolver(),
      reachability: MockNetworkReachabilityMonitor(),
      pollingInterval: 3600,
      defaultsSuite: suite,
      scheduler: MockPollScheduler(),
      timerManager: TimerManager(),
      gravityUpdater: MockGravityUpdater()
    )
    let discoveryService = PiholeDiscoveryService(
      networkInterface: MockLocalIPAddressResolver(),
      dnsServerResolver: MockEffectiveDNSServerResolver()
    )
    let view = SettingsView(
      serverLifecycle: MockServerLifecycleManaging(),
      initialTab: .defaults,
      startupStatus: .shared,
      defaultsSuite: suite,
      discoveryService: discoveryService,
      statusPoller: poller,
      notificationCoordinator: coordinator,
      loginItemService: loginItemService
    )
    let window = NSWindow(
      contentRect: NSRect(x: 0, y: 0, width: 580, height: 520),
      styleMask: [.titled, .closable],
      backing: .buffered,
      defer: false
    )
    window.identifier = NSUserInterfaceItemIdentifier("Settings")
    window.isReleasedWhenClosed = false
    window.contentView = NSHostingView(rootView: view)
    defer { window.close() }

    window.orderFront(nil)
    await waitUntil { !Defaults[.launchAtLogin(suite: suite)] }
    #expect(Defaults[.launchAtLogin(suite: suite)] == false)

    Defaults[.launchAtLogin(suite: suite)] = true
    await settle()
    NotificationCenter.default.post(
      name: NSWindow.didBecomeKeyNotification,
      object: window
    )
    await waitUntil { !Defaults[.launchAtLogin(suite: suite)] }
    #expect(Defaults[.launchAtLogin(suite: suite)] == false)

    await settle()
    #expect(loginItemService.registerCallCount == 0)
    #expect(loginItemService.unregisterCallCount == 0)
    #expect(loginItemService.openLoginItemsSettingsCallCount == 0)
  }
}

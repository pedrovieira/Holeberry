import AppKit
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

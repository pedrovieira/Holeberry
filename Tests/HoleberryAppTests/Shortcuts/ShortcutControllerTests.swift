import Defaults
import HoleberryCore
import HoleberryCoreTestSupport
import KeyboardShortcuts
import Testing

@MainActor
@Suite struct ShortcutControllerTests {
  private let defaultsSuite = TestDefaults.makeSuite()
  private let serverOperator = MockServerOperator()
  private let registrar = MockShortcutRegistrar()
  private let controller: ShortcutController

  init() {
    serverOperator.servers = [MenuFixture.home]
    let statusMonitor = ServerStatusPoller(
      serverOperator: serverOperator,
      networkInterface: MockLocalIPAddressResolver(),
      reachability: MockNetworkReachabilityMonitor(),
      pollingInterval: 3600,
      defaultsSuite: defaultsSuite,
      scheduler: MockPollScheduler(),
      timerManager: TimerManager(),
      gravityUpdater: MockGravityUpdater()
    )
    let browserTabCoordinator = BrowserTabCoordinator(
      monitor: MockAppFocusMonitor(),
      strategyFactory: MockUrlStrategyFactory(),
      defaultsSuite: defaultsSuite
    )
    let browserUnblockPresenter = BrowserDomainUnblockPresenter(
      unblocker: MockBrowserDomainUnblocking(),
      notifier: FakeBrowserUnblockNotifier(log: FakeEventLog()),
      serverCatalog: serverOperator,
      unblockConfirmation: { _ in false },
      isHistoryCheckEnabled: { false }
    )
    controller = ShortcutController(
      serverCatalog: serverOperator,
      domainUnblocker: MockDomainUnblocking(),
      browserUnblockPresenter: browserUnblockPresenter,
      browserTabCoordinator: browserTabCoordinator,
      statusMonitor: statusMonitor,
      notificationCoordinator: makeNotificationCoordinator(
        center: MockUserNotificationCenter(), defaultsSuite: defaultsSuite),
      shortcutRegistrar: registrar,
      defaultsSuite: defaultsSuite
    )
  }

  private var defaults: [UnblockDurationEntry] {
    DurationListRules.resetToDefaults()
  }

  private var without10s: [UnblockDurationEntry] {
    Array(defaults.dropFirst())
  }

  private var calls: Int {
    serverOperator.setBlockingCallCount
  }

  private func store(_ entries: [UnblockDurationEntry]) async {
    Defaults[.unblockDurations(suite: defaultsSuite)] = entries
    await settle()
  }

  private func press(_ name: KeyboardShortcuts.Name) async {
    registrar.press(name)
    await settle()
  }

  @Test func durationDeletedAgainAfterResetDoesNothing() async {
    await store(without10s)
    await store(defaults)
    registrar.assign(.disable10s)
    await press(.disable10s)
    #expect(calls == 1)
    await store(without10s)
    await press(.disable10s)
    #expect(calls == 1)
  }

  @Test func restoredDurationRunsOncePerPress() async {
    await store(without10s)
    await store(defaults)
    registrar.assign(.disable10s)
    await press(.disable10s)
    #expect(calls == 1)
    #expect(serverOperator.setBlockingLastEnabled == false)
    #expect(serverOperator.setBlockingLastDuration == 10)
  }

  @Test func durationRestoredTwiceRunsOncePerPress() async {
    await store(without10s)
    await store(defaults)
    registrar.assign(.disable10s)
    await store(without10s)
    await store(defaults)
    registrar.assign(.disable10s)
    await press(.disable10s)
    #expect(calls == 1)
  }

  @Test func restoredDurationHasNoShortcutUntilAssigned() async {
    registrar.assign(.disable10s)
    await store(without10s)
    await store(defaults)
    await press(.disable10s)
    #expect(calls == 0)
  }

  @Test func deletingOneDurationKeepsOtherShortcuts() async {
    registrar.assign(.disable30s)
    await store(without10s)
    await press(.disable30s)
    #expect(calls == 1)
    #expect(serverOperator.setBlockingLastDuration == 30)
  }

  @Test func reorderingAndAddingKeepsOneHandler() async {
    registrar.assign(.disable10s)
    await store(Array(defaults.reversed()))
    await store(DurationListRules.adding(seconds: 45, to: defaults))
    await press(.disable10s)
    #expect(calls == 1)
  }

  @Test func deletedCustomDurationDoesNothing() async {
    let custom = UnblockDurationEntry(seconds: 45)
    let name = KeyboardShortcuts.Name.durationShortcutName(for: custom)
    await store(defaults + [custom])
    registrar.assign(name)
    await press(name)
    #expect(calls == 1)
    await store(defaults)
    await press(name)
    #expect(calls == 1)
  }
}

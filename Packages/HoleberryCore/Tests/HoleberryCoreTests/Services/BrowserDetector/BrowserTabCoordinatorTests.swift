import Defaults
import Foundation
import HoleberryCoreTestSupport
import Testing

@testable import HoleberryCore

@Suite("BrowserTabCoordinator")
@MainActor
struct BrowserTabCoordinatorTests {
  @Test("returns .disabled when feature is off")
  func disabledWhenFeatureOff() {
    let suite = testDefaults(enableFeature: false)
    let coordinator = makeCoordinator(suite: suite)
    let result = coordinator.resolve()
    #expect(result == .disabled)
  }

  @Test("returns .noBrowser when no browser detected")
  func noBrowserWhenNoneDetected() {
    let suite = testDefaults()
    let coordinator = makeCoordinator(suite: suite)
    let result = coordinator.resolve()
    #expect(result == .noBrowser)
  }

  @Test("returns .permissionNeeded when permission not determined")
  func permissionNeeded() {
    let suite = testDefaults()
    let strategy = MockBrowserActiveUrlFetchingStrategy()
    strategy.stubbedAccessState = .notDetermined
    let coordinator = makeCoordinator(browser: .safari, strategy: strategy, suite: suite)
    let result = coordinator.resolve()
    #expect(result == .permissionNeeded(.safari))
  }

  @Test("returns .permissionDenied carrying the strategy's Automation pane")
  func permissionDeniedCarriesAutomationPane() {
    let suite = testDefaults()
    let strategy = MockBrowserActiveUrlFetchingStrategy()
    strategy.stubbedAccessState = .denied(.automation)
    let coordinator = makeCoordinator(browser: .chrome, strategy: strategy, suite: suite)
    let result = coordinator.resolve()
    #expect(result == .permissionDenied(.chrome, .automation))
  }

  @Test("a Gecko denial carries the Files & Folders pane")
  func geckoDeniedCarriesFilesAndFoldersPane() {
    let suite = testDefaults()
    let strategy = MockBrowserActiveUrlFetchingStrategy()
    strategy.stubbedAccessState = .denied(.filesAndFolders)
    let coordinator = makeCoordinator(browser: .firefox, strategy: strategy, suite: suite)
    let result = coordinator.resolve()
    #expect(result == .permissionDenied(.firefox, .filesAndFolders))
  }

  @Test("returns .url with domain when available")
  func urlResolved() {
    let suite = testDefaults()
    let strategy = MockBrowserActiveUrlFetchingStrategy()
    strategy.stubbedAccessState = .allowed
    strategy.stubbedURL = "https://example.com/page"
    let coordinator = makeCoordinator(browser: .safari, strategy: strategy, suite: suite)
    let result = coordinator.resolve()
    #expect(result == .url(.safari, "example.com"))
  }

  @Test("returns .noURL for an internal browser page")
  func internalPageReturnsNoURL() {
    let suite = testDefaults()
    let strategy = MockBrowserActiveUrlFetchingStrategy()
    strategy.stubbedURL = "chrome://settings"
    let coordinator = makeCoordinator(browser: .chrome, strategy: strategy, suite: suite)
    #expect(coordinator.resolve() == .noURL(.chrome))
  }

  // MARK: - lastSeenBrowser

  @Test("lastSeenBrowser returns nil when no browser is focused")
  func lastSeenBrowserNil() {
    let suite = testDefaults()
    let coordinator = makeCoordinator(suite: suite)
    #expect(coordinator.lastSeenBrowser == nil, "Should return nil when no browser is focused")
  }

  @Test("lastSeenBrowser returns the last-seen browser from the monitor")
  func lastSeenBrowserValue() {
    let suite = testDefaults()
    let coordinator = makeCoordinator(browser: .safari, suite: suite)
    #expect(coordinator.lastSeenBrowser == .safari, "Should return .safari when that browser is focused")
  }

  // MARK: - Tracked process

  @Test("resolve passes the tracked process to the strategy factory")
  func resolvePassesTrackedProcess() {
    let suite = testDefaults()
    let factory = MockUrlStrategyFactory()
    let monitor = MockAppFocusMonitor()
    monitor.lastSeenProcess = BrowserProcess.fixture(.firefox, pid: 200)
    let coordinator = BrowserTabCoordinator(
      monitor: monitor,
      strategyFactory: factory,
      defaultsSuite: suite
    )

    _ = coordinator.resolve()

    #expect(factory.strategyLastArgs?.browser == .firefox)
    #expect(factory.strategyLastArgs?.processIdentifier == 200)
  }

  // MARK: - requestPermissionIfNeededAndResolve

  @Test("requestPermissionIfNeededAndResolve returns .disabled when feature is off")
  func requestPermissionDisabledWhenFeatureOff() async {
    let suite = testDefaults(enableFeature: false)
    let coordinator = makeCoordinator(suite: suite)
    let result = await coordinator.requestPermissionIfNeededAndResolve()
    #expect(result == .disabled, "Should return .disabled when browser tab unblock is disabled")
  }

  @Test("requestPermissionIfNeededAndResolve returns .noBrowser when no browser detected")
  func requestPermissionNoBrowser() async {
    let suite = testDefaults()
    let coordinator = makeCoordinator(suite: suite)
    let result = await coordinator.requestPermissionIfNeededAndResolve()
    #expect(result == .noBrowser, "Should return .noBrowser when no browser is focused")
  }

  @Test("requestPermissionIfNeededAndResolve asks the strategy and resolves URL when permission not determined")
  func requestPermissionPromptsAndResolves() async {
    let suite = testDefaults()
    let strategy = MockBrowserActiveUrlFetchingStrategy()
    strategy.stubbedAccessStateQueue = [.notDetermined, .allowed]
    strategy.stubbedURL = "https://example.com/page"
    let coordinator = makeCoordinator(browser: .safari, strategy: strategy, suite: suite)
    let result = await coordinator.requestPermissionIfNeededAndResolve()
    #expect(strategy.requestAccessCallCount == 1, "Should have asked the strategy once")
    #expect(result == .url(.safari, "example.com"), "Should resolve to URL after permission is granted")
  }

  @Test("requestPermissionIfNeededAndResolve does not ask the strategy when already denied")
  func requestPermissionDeniedDoesNotPrompt() async {
    let suite = testDefaults()
    let strategy = MockBrowserActiveUrlFetchingStrategy()
    strategy.stubbedAccessState = .denied(.automation)
    strategy.stubbedURL = "https://example.com/page"
    let coordinator = makeCoordinator(browser: .chrome, strategy: strategy, suite: suite)
    let result = await coordinator.requestPermissionIfNeededAndResolve()
    #expect(strategy.requestAccessCallCount == 0, "A denial cannot be re-prompted for either mechanism")
    #expect(result == .permissionDenied(.chrome, .automation), "Should stay denied and carry the pane")
  }

  @Test("requestPermissionIfNeededAndResolve returns the denied state when the prompt is rejected")
  func requestPermissionPromptRejected() async {
    let suite = testDefaults()
    let strategy = MockBrowserActiveUrlFetchingStrategy()
    strategy.stubbedAccessStateQueue = [.notDetermined, .denied(.automation)]
    let coordinator = makeCoordinator(browser: .safari, strategy: strategy, suite: suite)
    let result = await coordinator.requestPermissionIfNeededAndResolve()
    #expect(strategy.requestAccessCallCount == 1, "Should have asked the strategy once")
    #expect(result == .permissionDenied(.safari, .automation), "A rejected prompt resolves to the denied state")
  }

  @Test("requestPermissionIfNeededAndResolve returns .noURL when no URL available")
  func requestPermissionNoURL() async {
    let suite = testDefaults()
    let strategy = MockBrowserActiveUrlFetchingStrategy()
    strategy.stubbedAccessStateQueue = [.notDetermined, .allowed]
    strategy.stubbedURL = nil
    let coordinator = makeCoordinator(browser: .safari, strategy: strategy, suite: suite)
    let result = await coordinator.requestPermissionIfNeededAndResolve()
    #expect(strategy.requestAccessCallCount == 1, "Should have asked the strategy once")
    #expect(result == .noURL(.safari), "Should return .noURL when no URL is available")
  }

  @Test("requestPermissionIfNeededAndResolve resolves URL without asking when already allowed")
  func requestPermissionIfNeededAlreadyAllowed() async {
    let suite = testDefaults()
    let strategy = MockBrowserActiveUrlFetchingStrategy()
    strategy.stubbedAccessState = .allowed
    strategy.stubbedURL = "https://example.com/page"
    let coordinator = makeCoordinator(browser: .safari, strategy: strategy, suite: suite)
    let result = await coordinator.requestPermissionIfNeededAndResolve()
    #expect(strategy.requestAccessCallCount == 0, "Should NOT ask when permission is already allowed")
    #expect(result == .url(.safari, "example.com"), "Should resolve to URL when permission is allowed")
  }

  @Test("requestPermissionIfNeededAndResolve does not ask again while a request is in flight")
  func requestPermissionInFlightDoesNotAskAgain() async {
    let suite = testDefaults()
    let strategy = MockBrowserActiveUrlFetchingStrategy()
    strategy.stubbedAccessState = .notDetermined
    strategy.stubbedAccessStateQueue = [.notDetermined, .notDetermined, .allowed]
    strategy.stubbedURL = "https://example.com/page"
    let gate = CallGate()
    strategy.requestAccessHandler = { await gate.wait() }
    let coordinator = makeCoordinator(browser: .safari, strategy: strategy, suite: suite)

    let firstTask = Task {
      await coordinator.requestPermissionIfNeededAndResolve() == .url(.safari, "example.com")
    }
    await waitUntil { strategy.requestAccessCallCount == 1 && gate.waitingCount == 1 }
    strategy.requestAccessHandler = nil

    let secondResult = await coordinator.requestPermissionIfNeededAndResolve()
    #expect(secondResult == .permissionNeeded(.safari))
    #expect(strategy.requestAccessCallCount == 1, "An in-flight request must not ask again")

    gate.releaseAll()
    let firstMatchesExpected = await firstTask.value
    #expect(strategy.requestAccessCallCount == 1)
    #expect(firstMatchesExpected)

    let nextResult = await coordinator.requestPermissionIfNeededAndResolve()
    #expect(strategy.requestAccessCallCount == 2, "A later request should ask again once the first finishes")
    #expect(nextResult == .permissionNeeded(.safari))
  }

  @Test("requestPermissionIfNeededAndResolve resolves the browser it asked about when focus changes meanwhile")
  func requestPermissionFocusChangeResolvesRequestedBrowser() async {
    let suite = testDefaults()
    let safari = MockBrowserActiveUrlFetchingStrategy(browser: .safari)
    safari.stubbedAccessStateQueue = [.notDetermined, .denied(.automation)]
    let chrome = MockBrowserActiveUrlFetchingStrategy(browser: .chrome)
    chrome.stubbedAccessState = .allowed
    chrome.stubbedURL = "https://chrome.example/page"
    let gate = CallGate()
    safari.requestAccessHandler = { await gate.wait() }
    let (coordinator, monitor) = makeCoordinatorAndMonitor(
      browser: .safari,
      strategiesByBrowser: [.safari: safari, .chrome: chrome],
      suite: suite
    )

    let requestTask = Task {
      await coordinator.requestPermissionIfNeededAndResolve() == .permissionDenied(.safari, .automation)
    }
    await waitUntil { safari.requestAccessCallCount == 1 && gate.waitingCount == 1 }

    safari.requestAccessHandler = nil
    monitor.lastSeenProcess = BrowserProcess.fixture(.chrome)
    gate.releaseAll()

    let resolvedRequestedBrowser = await requestTask.value
    #expect(resolvedRequestedBrowser, "The result after the dialog must describe the browser the request was for")
    #expect(chrome.getCurrentURLCallCount == 0, "The browser focused meanwhile must not be queried")
  }

  // MARK: - Helpers

  private func testDefaults(enableFeature: Bool = true) -> UserDefaults {
    let suite = TestDefaults.makeSuite()
    Defaults[.browserTabUnblockEnabled(suite: suite)] = enableFeature
    return suite
  }

  private func makeCoordinator(
    browser: Browser? = nil,
    strategy: MockBrowserActiveUrlFetchingStrategy = MockBrowserActiveUrlFetchingStrategy(),
    suite: UserDefaults
  ) -> BrowserTabCoordinator {
    let monitor = MockAppFocusMonitor()
    monitor.lastSeenProcess = browser.map { BrowserProcess.fixture($0) }
    let factory = MockUrlStrategyFactory(mockStrategy: strategy)
    return BrowserTabCoordinator(
      monitor: monitor,
      strategyFactory: factory,
      defaultsSuite: suite
    )
  }

  private func makeCoordinatorAndMonitor(
    browser: Browser,
    strategiesByBrowser: [Browser: MockBrowserActiveUrlFetchingStrategy],
    suite: UserDefaults
  ) -> (coordinator: BrowserTabCoordinator, monitor: MockAppFocusMonitor) {
    let monitor = MockAppFocusMonitor()
    monitor.lastSeenProcess = BrowserProcess.fixture(browser)
    let factory = TestUrlStrategyFactory(strategiesByBrowser: strategiesByBrowser)
    let coordinator = BrowserTabCoordinator(
      monitor: monitor,
      strategyFactory: factory,
      defaultsSuite: suite
    )
    return (coordinator, monitor)
  }
}

private final class TestUrlStrategyFactory: UrlFetchingStrategyFactory {
  private let strategiesByBrowser: [Browser: MockBrowserActiveUrlFetchingStrategy]
  private let fallbackStrategy = MockBrowserActiveUrlFetchingStrategy()

  init(strategiesByBrowser: [Browser: MockBrowserActiveUrlFetchingStrategy]) {
    self.strategiesByBrowser = strategiesByBrowser
  }

  func strategy(for process: BrowserProcess) -> any BrowserActiveUrlFetchingStrategy {
    strategiesByBrowser[process.browser] ?? fallbackStrategy
  }
}

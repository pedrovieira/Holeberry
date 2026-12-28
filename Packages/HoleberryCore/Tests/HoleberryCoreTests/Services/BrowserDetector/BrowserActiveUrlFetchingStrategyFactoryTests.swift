import Foundation
import HoleberryCoreTestSupport
import Testing

@testable import HoleberryCore

@Suite("BrowserActiveUrlFetchingStrategyFactory")
// swiftlint:disable:next type_name
struct BrowserActiveUrlFetchingStrategyFactoryTests {
  private let factory = BrowserActiveUrlFetchingStrategyFactory(
    permissionChecker: AutomationPermissionChecker(),
    scriptExecutor: LiveAppleScriptExecutor(),
    openFileLister: MockProcessOpenFileLister()
  )

  @Test("WebKit browsers use WebKitUrlFetchingStrategy")
  func webKitStrategy() {
    for browser in [Browser.safari, .safariTechnologyPreview, .orion, .orionRC] {
      let strategy = factory.strategy(for: .fixture(browser))
      #expect(strategy is WebKitUrlFetchingStrategy)
    }
  }

  @Test("Chrome, Chromium, and Ungoogled Chromium use ChromiumUrlFetchingStrategy")
  func chromeStrategy() {
    for browser in [Browser.chrome, .chromium] {
      let strategy = factory.strategy(for: .fixture(browser))
      #expect(strategy is ChromiumUrlFetchingStrategy)
    }
  }

  @Test("Firefox uses GeckoSessionStoreUrlFetchingStrategy")
  func firefoxStrategy() {
    let strategy = factory.strategy(for: .fixture(.firefox))
    #expect(strategy is GeckoSessionStoreUrlFetchingStrategy)
  }

  @Test("Zen uses GeckoSessionStoreUrlFetchingStrategy")
  func zenStrategy() {
    let strategy = factory.strategy(for: .fixture(.zen))
    #expect(strategy is GeckoSessionStoreUrlFetchingStrategy)
  }

  @Test("Waterfox uses GeckoSessionStoreUrlFetchingStrategy")
  func waterfoxStrategy() {
    let strategy = factory.strategy(for: .fixture(.waterfox))
    #expect(strategy is GeckoSessionStoreUrlFetchingStrategy)
  }

  @Test("Floorp uses GeckoSessionStoreUrlFetchingStrategy")
  func floorpStrategy() {
    let strategy = factory.strategy(for: .fixture(.floorp))
    #expect(strategy is GeckoSessionStoreUrlFetchingStrategy)
    #expect(strategy.browser == .floorp)
  }

  @Test("Every browser is paired with a strategy built for that browser")
  func strategyIsBuiltForItsBrowser() {
    for browser in Browser.allCases {
      #expect(factory.strategy(for: .fixture(browser)).browser == browser)
    }
  }

  @Test("New Chromium browsers use ChromiumUrlFetchingStrategy")
  func newChromiumBrowsersStrategy() {
    for browser in [Browser.dia, .comet, .yandex, .ecosia, .operaGX, .operaNeon, .operaAir, .yab, .yabDev] {
      let strategy = factory.strategy(for: .fixture(browser))
      #expect(strategy is ChromiumUrlFetchingStrategy)
    }
  }

  @Test("Helium uses ChromiumUrlFetchingStrategy")
  func heliumStrategy() {
    let strategy = factory.strategy(for: .fixture(.helium))
    #expect(strategy is ChromiumUrlFetchingStrategy)
  }

  @Test("Dew uses ChromiumUrlFetchingStrategy")
  func dewStrategy() {
    let strategy = factory.strategy(for: .fixture(.dew))
    #expect(strategy is ChromiumUrlFetchingStrategy)
    #expect(strategy.browser == .dew)
  }

  @Test("Cra uses ChromiumUrlFetchingStrategy")
  func craStrategy() {
    let strategy = factory.strategy(for: .fixture(.cra))
    #expect(strategy is ChromiumUrlFetchingStrategy)
    #expect(strategy.browser == .cra)
  }

  @Test("Melon uses ChromiumUrlFetchingStrategy")
  func melonStrategy() {
    let strategy = factory.strategy(for: .fixture(.melon))
    #expect(strategy is ChromiumUrlFetchingStrategy)
    #expect(strategy.browser == .melon)
  }

  @Test("Bay uses ChromiumUrlFetchingStrategy")
  func bayStrategy() {
    let strategy = factory.strategy(for: .fixture(.bay))
    #expect(strategy is ChromiumUrlFetchingStrategy)
    #expect(strategy.browser == .bay)
  }

  @Test("Bay Nightly process targets Bay Nightly in the AppleScript tell block")
  func bayNightlyTellsBayNightly() {
    let executor = MockAppleScriptExecutor()
    let mockFactory = BrowserActiveUrlFetchingStrategyFactory(
      permissionChecker: MockPermissionChecker(),
      scriptExecutor: executor,
      openFileLister: MockProcessOpenFileLister()
    )
    let process = BrowserProcess.fixture(.bay, bundleURL: URL(fileURLWithPath: "/Applications/Bay Nightly.app"))
    let strategy = mockFactory.strategy(for: process)
    _ = strategy.getCurrentURL()
    #expect(executor.lastSource?.contains("tell application \"Bay Nightly\"") == true)
  }

  @Test("Bay process targets Bay in the AppleScript tell block")
  func bayTellsBay() {
    let executor = MockAppleScriptExecutor()
    let mockFactory = BrowserActiveUrlFetchingStrategyFactory(
      permissionChecker: MockPermissionChecker(),
      scriptExecutor: executor,
      openFileLister: MockProcessOpenFileLister()
    )
    let process = BrowserProcess.fixture(.bay, bundleURL: URL(fileURLWithPath: "/Applications/Bay.app"))
    let strategy = mockFactory.strategy(for: process)
    _ = strategy.getCurrentURL()
    #expect(executor.lastSource?.contains("tell application \"Bay\"") == true)
  }

  @Test("Aside uses ChromiumUrlFetchingStrategy")
  func asideStrategy() {
    let strategy = factory.strategy(for: .fixture(.aside))
    #expect(strategy is ChromiumUrlFetchingStrategy)
    #expect(strategy.browser == .aside)
  }

  @Test("Phi and Phi Canary use ChromiumUrlFetchingStrategy")
  func phiStrategy() {
    for browser in [Browser.phi, .phiCanary] {
      let strategy = factory.strategy(for: .fixture(browser))
      #expect(strategy is ChromiumUrlFetchingStrategy)
      #expect(strategy.browser == browser)
    }
  }

  @Test("Zigzag uses ChromiumUrlFetchingStrategy even though it is a WebKit browser")
  func zigzagStrategy() {
    let strategy = factory.strategy(for: .fixture(.zigzag))
    #expect(strategy is ChromiumUrlFetchingStrategy)
    #expect(strategy.browser == .zigzag)
  }

  @Test("Arc uses ChromiumUrlFetchingStrategy")
  func arcStrategy() {
    let strategy = factory.strategy(for: .fixture(.arc))
    #expect(strategy is ChromiumUrlFetchingStrategy)
  }

  @Test("Ardia uses ChromiumUrlFetchingStrategy")
  func ardiaStrategy() {
    let strategy = factory.strategy(for: .fixture(.ardia))
    #expect(strategy is ChromiumUrlFetchingStrategy)
    #expect(strategy.browser == .ardia)
  }

  @Test("LibreWolf, Pale Moon, and SeaMonkey use GeckoSessionStoreUrlFetchingStrategy")
  func newGeckoBrowsersStrategy() {
    for browser in [Browser.librewolf, .paleMoon, .seamonkey] {
      let strategy = factory.strategy(for: .fixture(browser))
      #expect(strategy is GeckoSessionStoreUrlFetchingStrategy)
      #expect(strategy.browser == browser)
    }
  }

  @Test("Factory supports every browser case without crashing")
  func allBrowsersSupported() {
    for browser in Browser.allCases {
      let strategy = factory.strategy(for: .fixture(browser))
      #expect(
        strategy is WebKitUrlFetchingStrategy
          || strategy is GeckoSessionStoreUrlFetchingStrategy
          || strategy is ChromiumUrlFetchingStrategy
      )
    }
  }
}

import Foundation
import Testing

@testable import HoleberryCore

@Suite("GeckoProfileLayout")
struct GeckoProfileLayoutTests {
  @Test("Firefox family uses the Firefox layout")
  func firefoxFamilyLayout() {
    for browser in [Browser.firefox, .firefoxDeveloperEdition, .firefoxNightly] {
      let layout = GeckoProfileLayout(browser: browser)
      #expect(layout?.supportDirName == "Firefox")
      #expect(layout?.category == "firefox-sessionstore")
      #expect(layout?.sessionStoreFiles == GeckoSessionStoreUrlFetchingStrategy.firefoxSessionStoreFiles)
    }
  }

  @Test("Zen uses the zen layout")
  func zenLayout() {
    let layout = GeckoProfileLayout(browser: .zen)
    #expect(layout?.supportDirName == "zen")
    #expect(layout?.category == "zen-sessionstore")
    #expect(layout?.sessionStoreFiles == GeckoSessionStoreUrlFetchingStrategy.firefoxSessionStoreFiles)
  }

  @Test("Waterfox uses the Waterfox layout")
  func waterfoxLayout() {
    let layout = GeckoProfileLayout(browser: .waterfox)
    #expect(layout?.supportDirName == "Waterfox")
    #expect(layout?.category == "waterfox-sessionstore")
    #expect(layout?.sessionStoreFiles == GeckoSessionStoreUrlFetchingStrategy.firefoxSessionStoreFiles)
  }

  @Test("Floorp uses the Floorp layout")
  func floorpLayout() {
    let layout = GeckoProfileLayout(browser: .floorp)
    #expect(layout?.supportDirName == "Floorp")
    #expect(layout?.category == "floorp-sessionstore")
    #expect(layout?.sessionStoreFiles == GeckoSessionStoreUrlFetchingStrategy.firefoxSessionStoreFiles)
  }

  @Test("LibreWolf uses the LibreWolf layout")
  func librewolfLayout() {
    let layout = GeckoProfileLayout(browser: .librewolf)
    #expect(layout?.supportDirName == "librewolf")
    #expect(layout?.category == "librewolf-sessionstore")
    #expect(layout?.sessionStoreFiles == GeckoSessionStoreUrlFetchingStrategy.firefoxSessionStoreFiles)
  }

  @Test("Pale Moon uses the Pale Moon layout")
  func paleMoonLayout() {
    let layout = GeckoProfileLayout(browser: .paleMoon)
    #expect(layout?.supportDirName == "Pale Moon")
    #expect(layout?.category == "palemoon-sessionstore")
    #expect(layout?.sessionStoreFiles == ["sessionstore.js"])
  }

  @Test("SeaMonkey uses the SeaMonkey layout")
  func seamonkeyLayout() {
    let layout = GeckoProfileLayout(browser: .seamonkey)
    #expect(layout?.supportDirName == "SeaMonkey")
    #expect(layout?.category == "seamonkey-sessionstore")
    #expect(layout?.sessionStoreFiles == ["sessionstore.json"])
  }

  @Test("non-Gecko browsers have no layout")
  func nonGeckoBrowsersHaveNoLayout() {
    #expect(GeckoProfileLayout(browser: .safari) == nil)
    #expect(GeckoProfileLayout(browser: .chrome) == nil)
  }
}

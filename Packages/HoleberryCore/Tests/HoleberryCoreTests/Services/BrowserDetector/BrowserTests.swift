import Foundation
import Testing

@testable import HoleberryCore

@Suite("Browser")
struct BrowserTests {
  @Test("all browsers have valid bundle IDs")
  func allHaveBundleIDs() {
    for browser in Browser.allCases {
      #expect(browser.bundleID.isEmpty == false)
      #expect(browser.appName.isEmpty == false)
    }
  }

  @Test("Ardia is recognized by its release bundle ID and named Ardia")
  func ardiaIdentity() {
    #expect(Browser.ardia.bundleID == "com.ardia.browser")
    #expect(Browser.ardia.appName == "Ardia")
    #expect(Browser(rawValue: "com.ardia.browser") == .ardia)
  }

  @Test("Yab release and development builds are recognized by their bundle IDs")
  func yabIdentities() {
    #expect(Browser.yab.bundleID == "dev.serafim.fast")
    #expect(Browser.yab.appName == "Yab")
    #expect(Browser.yabDev.bundleID == "dev.serafim.fast.dev")
    #expect(Browser.yabDev.appName == "Yab Dev")
    #expect(Browser(rawValue: "dev.serafim.fast") == .yab)
    #expect(Browser(rawValue: "dev.serafim.fast.dev") == .yabDev)
  }

  @Test("Floorp is recognized by its stable bundle ID and named Floorp")
  func floorpIdentity() {
    #expect(Browser.floorp.bundleID == "app.floorp.Floorp")
    #expect(Browser.floorp.appName == "Floorp")
    #expect(Browser(rawValue: "app.floorp.Floorp") == .floorp)
  }

  @Test("Dew is recognized by its release bundle ID and named Dew")
  func dewIdentity() {
    #expect(Browser.dew.bundleID == "com.dewbrowser.macos")
    #expect(Browser.dew.appName == "Dew")
    #expect(Browser(rawValue: "com.dewbrowser.macos") == .dew)
  }

  @Test("Cra is recognized by its release bundle ID and named Cra")
  func craIdentity() {
    #expect(Browser.cra.bundleID == "dk.kildahl.cra")
    #expect(Browser.cra.appName == "Cra")
    #expect(Browser(rawValue: "dk.kildahl.cra") == .cra)
  }

  @Test("Melon is recognized by its release bundle ID and named Melon")
  func melonIdentity() {
    #expect(Browser.melon.bundleID == "surf.melon.browser")
    #expect(Browser.melon.appName == "Melon")
    #expect(Browser(rawValue: "surf.melon.browser") == .melon)
  }

  @Test("Bay is recognized by its release bundle ID and named Bay")
  func bayIdentity() {
    #expect(Browser.bay.bundleID == "in.krishkalaria.bay")
    #expect(Browser.bay.appName == "Bay")
    #expect(Browser(rawValue: "in.krishkalaria.bay") == .bay)
  }

  @Test("Bay Nightly uses its bundle file name as the scripting name")
  func bayNightlyScriptingName() {
    let bundleURL = URL(fileURLWithPath: "/Applications/Bay Nightly.app")
    #expect(Browser.bay.scriptingName(bundleURL: bundleURL) == "Bay Nightly")
  }

  @Test("Bay uses Bay as the scripting name")
  func bayScriptingName() {
    let bundleURL = URL(fileURLWithPath: "/Applications/Bay.app")
    #expect(Browser.bay.scriptingName(bundleURL: bundleURL) == "Bay")
  }

  @Test("Bay without a bundle URL uses Bay as the scripting name")
  func bayWithoutBundleURLScriptingName() {
    #expect(Browser.bay.scriptingName(bundleURL: nil) == "Bay")
  }

  @Test("Other browsers ignore a bundle file name of Bay Nightly.app")
  func otherBrowserScriptingName() {
    let bundleURL = URL(fileURLWithPath: "/Applications/Bay Nightly.app")
    #expect(Browser.chrome.scriptingName(bundleURL: bundleURL) == "Google Chrome")
  }

  @Test("LibreWolf, Pale Moon, and SeaMonkey are recognized by their bundle IDs")
  func newGeckoIdentities() {
    #expect(Browser(rawValue: "net.librewolf.librewolf") == .librewolf)
    #expect(Browser.librewolf.appName == "LibreWolf")
    #expect(Browser(rawValue: "org.mozilla.pale moon") == .paleMoon)  // literal space
    #expect(Browser.paleMoon.appName == "Pale Moon")
    #expect(Browser(rawValue: "org.mozilla.seamonkey") == .seamonkey)
    #expect(Browser.seamonkey.appName == "SeaMonkey")
  }
}

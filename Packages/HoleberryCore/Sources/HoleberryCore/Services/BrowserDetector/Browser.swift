import Foundation

public enum Browser: String, CaseIterable, Sendable {
  // WebKit
  case safari = "com.apple.Safari"
  case safariTechnologyPreview = "com.apple.SafariTechnologyPreview"
  case orion = "com.kagi.kagimacOS"
  case orionRC = "com.kagi.kagimacOS.RC"
  // Chromium and Ungoogled Chromium share a bundle ID and application name.
  case chromium = "org.chromium.Chromium"
  // Chrome
  case chrome = "com.google.Chrome"
  case chromeBeta = "com.google.Chrome.beta"
  case chromeDev = "com.google.Chrome.dev"
  case chromeCanary = "com.google.Chrome.canary"
  // Edge
  case edge = "com.microsoft.edgemac"
  case edgeBeta = "com.microsoft.edgemac.beta"
  case edgeDev = "com.microsoft.edgemac.dev"
  case edgeCanary = "com.microsoft.edgemac.canary"
  // Brave
  case brave = "com.brave.Browser"
  case braveBeta = "com.brave.Browser.beta"
  case braveNightly = "com.brave.Browser.nightly"
  // Arc
  case arc = "company.thebrowser.Browser"
  case dia = "company.thebrowser.dia"
  // Ardia
  case ardia = "com.ardia.browser"
  // Yab (WebKit and, on Apple silicon, Chromium)
  case yab = "dev.serafim.fast"
  case yabDev = "dev.serafim.fast.dev"
  // Opera
  case opera = "com.operasoftware.Opera"
  case operaNext = "com.operasoftware.OperaNext"
  case operaDeveloper = "com.operasoftware.OperaDeveloper"
  case operaGX = "com.operasoftware.OperaGX"
  case operaNeon = "com.operasoftware.OperaNeon"
  case operaAir = "com.operasoftware.OperaAir"
  // Perplexity
  case comet = "ai.perplexity.comet"
  // Yandex
  case yandex = "ru.yandex.desktop.yandex-browser"
  // Ecosia
  case ecosia = "org.ecosia.browser"
  // Vivaldi
  case vivaldi = "com.vivaldi.Vivaldi"
  case vivaldiSnapshot = "com.vivaldi.Vivaldi.snapshot"
  // Helium
  case helium = "net.imput.helium"
  // Dew
  case dew = "com.dewbrowser.macos"
  // Cra
  case cra = "dk.kildahl.cra"
  // Melon
  case melon = "surf.melon.browser"
  // Bay
  case bay = "in.krishkalaria.bay"
  // Aside
  case aside = "at.studio.AsideBrowser"
  // Phi
  case phi = "com.phibrowser.Mac"
  case phiCanary = "com.phibrowser.canary.Mac"
  // Zigzag (WebKit, with the Chromium active-tab AppleScript command)
  case zigzag = "wang.zigao.zigzag"
  // Firefox
  case firefox = "org.mozilla.firefox"
  case firefoxDeveloperEdition = "org.mozilla.firefoxdeveloperedition"
  case firefoxNightly = "org.mozilla.nightly"
  // Zen Browser
  case zen = "app.zen-browser.zen"
  // Waterfox
  case waterfox = "net.waterfox.waterfox"
  // Floorp
  case floorp = "app.floorp.Floorp"
  // LibreWolf
  case librewolf = "net.librewolf.librewolf"
  // Pale Moon
  case paleMoon = "org.mozilla.pale moon"
  // SeaMonkey
  case seamonkey = "org.mozilla.seamonkey"

  public var bundleID: String { rawValue }

  public var appName: String {
    switch self {
    case .safari: return "Safari"
    case .safariTechnologyPreview: return "Safari Technology Preview"
    case .orion: return "Orion"
    case .orionRC: return "Orion RC"
    case .chromium: return "Chromium"
    case .chrome: return "Google Chrome"
    case .chromeBeta: return "Google Chrome Beta"
    case .chromeDev: return "Google Chrome Dev"
    case .chromeCanary: return "Google Chrome Canary"
    case .edge: return "Microsoft Edge"
    case .edgeBeta: return "Microsoft Edge Beta"
    case .edgeDev: return "Microsoft Edge Dev"
    case .edgeCanary: return "Microsoft Edge Canary"
    case .brave: return "Brave Browser"
    case .braveBeta: return "Brave Browser Beta"
    case .braveNightly: return "Brave Browser Nightly"
    case .arc: return "Arc"
    case .dia: return "Dia"
    case .ardia: return "Ardia"
    case .yab: return "Yab"
    case .yabDev: return "Yab Dev"
    case .opera: return "Opera"
    case .operaNext: return "Opera Next"
    case .operaDeveloper: return "Opera Developer"
    case .operaGX: return "Opera GX"
    case .operaNeon: return "Opera Neon"
    case .operaAir: return "Opera Air"
    case .comet: return "Comet"
    case .yandex: return "Yandex"
    case .ecosia: return "Ecosia Browser"
    case .vivaldi: return "Vivaldi"
    case .vivaldiSnapshot: return "Vivaldi Snapshot"
    case .helium: return "Helium"
    case .dew: return "Dew"
    case .cra: return "Cra"
    case .melon: return "Melon"
    case .bay: return "Bay"
    case .aside: return "Aside"
    case .phi: return "Phi"
    case .phiCanary: return "Phi Canary"
    case .zigzag: return "Zigzag"
    case .firefox: return "Firefox"
    case .firefoxDeveloperEdition: return "Firefox Developer Edition"
    case .firefoxNightly: return "Firefox Nightly"
    case .zen: return "Zen Browser"
    case .waterfox: return "Waterfox"
    case .floorp: return "Floorp"
    case .librewolf: return "LibreWolf"
    case .paleMoon: return "Pale Moon"
    case .seamonkey: return "SeaMonkey"
    }
  }

  /// The application name that AppleScript uses to reach the app at `bundleURL`.
  public func scriptingName(bundleURL: URL?) -> String {
    // Bay and Bay Nightly share a bundle ID, so only the file name tells them apart.
    if self == .bay, bundleURL?.lastPathComponent == "Bay Nightly.app" {
      return "Bay Nightly"
    }
    return appName
  }
}

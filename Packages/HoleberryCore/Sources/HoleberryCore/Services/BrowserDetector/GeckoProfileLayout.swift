/// The on-disk layout and log category for a Gecko-family browser.
struct GeckoProfileLayout: Equatable, Sendable {
  let supportDirName: String
  let category: String
  let sessionStoreFiles: [String]

  /// Returns the layout for a Gecko browser, or `nil` for other engines.
  init?(browser: Browser) {
    switch browser {
    case .firefox, .firefoxDeveloperEdition, .firefoxNightly:
      supportDirName = "Firefox"
      category = "firefox-sessionstore"
      sessionStoreFiles = GeckoSessionStoreUrlFetchingStrategy.firefoxSessionStoreFiles
    case .zen:
      supportDirName = "zen"
      category = "zen-sessionstore"
      sessionStoreFiles = GeckoSessionStoreUrlFetchingStrategy.firefoxSessionStoreFiles
    case .waterfox:
      supportDirName = "Waterfox"
      category = "waterfox-sessionstore"
      sessionStoreFiles = GeckoSessionStoreUrlFetchingStrategy.firefoxSessionStoreFiles
    case .floorp:
      supportDirName = "Floorp"
      category = "floorp-sessionstore"
      sessionStoreFiles = GeckoSessionStoreUrlFetchingStrategy.firefoxSessionStoreFiles
    case .librewolf:
      // Folder comes from application.ini Profile=librewolf (lowercase).
      supportDirName = "librewolf"
      category = "librewolf-sessionstore"
      sessionStoreFiles = GeckoSessionStoreUrlFetchingStrategy.firefoxSessionStoreFiles
    case .paleMoon:
      supportDirName = "Pale Moon"
      category = "palemoon-sessionstore"
      sessionStoreFiles = ["sessionstore.js"]
    case .seamonkey:
      supportDirName = "SeaMonkey"
      category = "seamonkey-sessionstore"
      sessionStoreFiles = ["sessionstore.json"]
    default:
      return nil
    }
  }
}

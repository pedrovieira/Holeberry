import Foundation

public protocol UrlFetchingStrategyFactory {
  func strategy(for process: BrowserProcess) -> any BrowserActiveUrlFetchingStrategy
}

public struct BrowserActiveUrlFetchingStrategyFactory: UrlFetchingStrategyFactory {
  public let permissionChecker: any PermissionChecker
  public let scriptExecutor: any AppleScriptExecutor
  private let openFileLister: any ProcessOpenFileListing

  public init(
    permissionChecker: any PermissionChecker,
    scriptExecutor: any AppleScriptExecutor,
    openFileLister: any ProcessOpenFileListing
  ) {
    self.permissionChecker = permissionChecker
    self.scriptExecutor = scriptExecutor
    self.openFileLister = openFileLister
  }

  public func strategy(for process: BrowserProcess) -> any BrowserActiveUrlFetchingStrategy {
    let browser = process.browser

    if let layout = GeckoProfileLayout(browser: browser) {
      return GeckoSessionStoreUrlFetchingStrategy(
        browser: browser,
        supportDirName: layout.supportDirName,
        category: layout.category,
        sessionStoreFiles: layout.sessionStoreFiles,
        process: process,
        openFileLister: openFileLister
      )
    }

    switch browser {
    case .safari, .safariTechnologyPreview, .orion, .orionRC:
      return WebKitUrlFetchingStrategy(
        browser: browser,
        applicationName: browser.scriptingName(bundleURL: process.application.bundleURL),
        permissionChecker: permissionChecker,
        scriptExecutor: scriptExecutor
      )

    // Browsers whose scripting dictionary defines the Chromium active-tab command.
    // Yab is hybrid (WebKit and Chromium) but uses the same expression for both engines.
    case .chromium,
      .edge, .edgeBeta, .edgeDev, .edgeCanary,
      .brave, .braveBeta, .braveNightly,
      .arc, .dia,
      .ardia,
      .yab, .yabDev,
      .opera, .operaNext, .operaDeveloper, .operaGX, .operaNeon, .operaAir,
      .comet,
      .yandex,
      .ecosia,
      .vivaldi, .vivaldiSnapshot,
      .helium,
      .dew,
      .cra,
      .melon,
      .bay,
      .aside,
      .phi, .phiCanary,
      .zigzag,
      .chrome, .chromeBeta, .chromeDev, .chromeCanary:
      return ChromiumUrlFetchingStrategy(
        browser: browser,
        applicationName: browser.scriptingName(bundleURL: process.application.bundleURL),
        permissionChecker: permissionChecker,
        scriptExecutor: scriptExecutor
      )

    default:
      fatalError("Unsupported browser: \(browser)")
    }
  }
}

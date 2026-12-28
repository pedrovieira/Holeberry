import Foundation
import HoleberryCore

extension BrowserProcess {
  /// A process with a fixed pid and optional bundle URL and launch date.
  public static func fixture(
    _ browser: Browser,
    pid: pid_t = 100,
    bundleURL: URL? = nil,
    launchDate: Date? = nil
  ) -> BrowserProcess {
    let application = RunningApplicationInfo(
      bundleIdentifier: browser.bundleID,
      processIdentifier: pid,
      bundleURL: bundleURL,
      launchDate: launchDate
    )
    guard let process = BrowserProcess(application: application) else {
      preconditionFailure("Known browser \(browser) must construct a BrowserProcess")
    }
    return process
  }
}

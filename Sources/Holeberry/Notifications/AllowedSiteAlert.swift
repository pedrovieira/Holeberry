import AppKit

/// Asks whether to write an allowlist entry when Pi-hole recently allowed the site.
@MainActor
enum AllowedSiteAlert {
  static func confirmUnblockAnyway(domains: [String]) -> Bool {
    let alert = NSAlert()
    alert.messageText = title(for: domains)
    alert.informativeText =
      "Something else may be blocking it, like an ad blocker or another network configuration."
    alert.addButton(withTitle: "OK")
    alert.addButton(withTitle: "Unblock Anyway")

    // Activate first so the modal alert becomes key in a menu-bar app.
    NSApp.activate(ignoringOtherApps: true)
    return alert.runModal() == .alertSecondButtonReturn
  }

  static func title(for domains: [String]) -> String {
    switch domains.count {
    case 0:
      return "Pi-hole isn't blocking this site"
    case 1:
      return "Pi-hole isn't blocking \(domains[0])"
    case 2:
      return "Pi-hole isn't blocking \(domains[0]) and \(domains[1])"
    default:
      let list = domains.dropLast().joined(separator: ", ") + ", and " + domains[domains.count - 1]
      return "Pi-hole isn't blocking \(list)"
    }
  }
}

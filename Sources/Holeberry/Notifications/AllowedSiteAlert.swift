import AppKit

/// Asks whether to write an allowlist entry when Pi-hole recently allowed the site.
@MainActor
protocol AllowedSiteAlertPresenting {
  func confirmUnblockAnyway(domains: [String]) -> Bool
}

struct NSAllowedSiteAlert: AllowedSiteAlertPresenting {
  func confirmUnblockAnyway(domains: [String]) -> Bool {
    let alert = NSAlert()
    alert.messageText = Self.title(for: domains)
    alert.informativeText =
      "Pi-hole allowed recent queries from this Mac. Check your browser settings or ad blocker. "
      + "Other page resources may still be blocked; check Recently Blocked."
    alert.addButton(withTitle: "OK")
    alert.addButton(withTitle: "Unblock Anyway")

    // Activate first so the modal alert becomes key in a menu-bar app.
    NSApp.activate(ignoringOtherApps: true)
    return alert.runModal() == .alertSecondButtonReturn
  }

  static func title(for domains: [String]) -> String {
    switch domains.count {
    case 0:
      return "This site isn't blocked by Pi-hole"
    case 1:
      return "\(domains[0]) isn't blocked by Pi-hole"
    case 2:
      return "\(domains[0]) and \(domains[1]) aren't blocked by Pi-hole"
    default:
      let list = domains.dropLast().joined(separator: ", ") + ", and " + domains[domains.count - 1]
      return "\(list) aren't blocked by Pi-hole"
    }
  }
}

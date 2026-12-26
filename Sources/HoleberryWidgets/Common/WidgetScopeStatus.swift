import Foundation
import HoleberryCore

/// Status, availability, and guidance rules for a widget's scoped snapshot at a render date.
struct WidgetScopeStatus: Equatable, Sendable {
  enum Guidance: Equatable, Sendable {
    case editWidget
    case setupRequired
    case noServers
    case serverRemoved
  }

  let snapshot: QueryStatisticsSnapshot
  let date: Date

  var guidance: Guidance? {
    // Editing the widget is the only remedy for an unreadable selection, so it
    // outranks the setup guidance that storage alone would produce.
    if snapshot.scope == .noTarget { return .editWidget }
    if snapshot.setupRequired { return .setupRequired }
    guard !snapshot.observations.isEmpty else {
      return isScopedToServer ? .serverRemoved : .noServers
    }
    return nil
  }

  var availability: QueryStatisticsAvailability {
    snapshot.availability(at: date)
  }

  var isScopedToServer: Bool {
    if case .server = snapshot.scope { return true }
    return false
  }

  var selectedServerName: String? {
    guard isScopedToServer else { return nil }
    return snapshot.servers.first?.displayName
  }

  var statusText: String {
    if snapshot.scope == .noTarget { return "No server selected" }
    if isScopedToServer {
      if let selectedServerName { return selectedServerName }
      return snapshot.setupRequired ? "Server" : "Server removed"
    }
    switch availability {
    case .allAvailable: return "All servers online"
    case .someAvailable: return "Some servers unavailable"
    case .noneAvailable: return "All servers unavailable"
    case .notChecked: return "All servers"
    }
  }

  var hasHealthyServer: Bool {
    availability == .allAvailable || availability == .someAvailable
  }

  var lastCheckedAt: Date? {
    snapshot.lastCheckedAt
  }

  static func updatedText(for date: Date) -> String {
    let components = Calendar.autoupdatingCurrent.dateComponents([.hour, .minute], from: date)
    return String(format: "Updated %02dh%02d", components.hour ?? 0, components.minute ?? 0)
  }

  /// Status name and availability parts for VoiceOver.
  var accessibilityParts: [String] {
    var parts: [String] = []
    if isScopedToServer {
      if let selectedServerName { parts.append(selectedServerName) }
      parts.append(availabilityAccessibilityText)
    } else {
      parts.append(statusText)
    }
    if hasHealthyServer {
      parts.append("24 hours")
    }
    return parts
  }

  var availabilityAccessibilityText: String {
    switch availability {
    case .allAvailable: return "Available"
    case .someAvailable: return "Partially available"
    case .noneAvailable: return "Unavailable"
    case .notChecked: return "Availability not checked"
    }
  }
}

extension WidgetScopeStatus.Guidance {
  var title: String {
    switch self {
    case .editWidget: return "Edit widget to choose a server"
    case .setupRequired: return "Open Holeberry to finish setup"
    case .noServers: return "Add a server in Holeberry"
    case .serverRemoved: return "Server removed"
    }
  }

  var detail: String? {
    switch self {
    case .editWidget, .setupRequired, .noServers: return nil
    case .serverRemoved: return "Edit widget to choose another server"
    }
  }
}

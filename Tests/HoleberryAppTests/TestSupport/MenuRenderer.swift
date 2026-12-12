import AppKit
import HoleberryCore

/// Renders an `NSMenu` tree as stable text, one line per item, for menu structure tests.
@MainActor
enum MenuRenderer {
  static func render(_ menu: NSMenu) -> String {
    var lines: [String] = []
    appendItems(of: menu, level: 0, to: &lines)
    return lines.joined(separator: "\n")
  }

  /// Renders one item and, when present, its submenu.
  static func render(_ item: NSMenuItem) -> String {
    var lines: [String] = []
    appendItem(item, level: 0, to: &lines)
    return lines.joined(separator: "\n")
  }

  /// Renders one item without its submenu.
  static func renderRow(_ item: NSMenuItem) -> String {
    line(for: item, level: 0)
  }

  private static func appendItems(of menu: NSMenu, level: Int, to lines: inout [String]) {
    for item in menu.items {
      appendItem(item, level: level, to: &lines)
    }
  }

  private static func appendItem(_ item: NSMenuItem, level: Int, to lines: inout [String]) {
    lines.append(line(for: item, level: level))
    if let submenu = item.submenu {
      appendItems(of: submenu, level: level + 1, to: &lines)
    }
  }

  private static func line(for item: NSMenuItem, level: Int) -> String {
    let indent = String(repeating: "  ", count: level)
    if item.isSeparatorItem { return indent + "---" }

    var fields = [indent + title(for: item)]
    appendDetailFields(of: item, to: &fields)
    return fields.joined(separator: "  ")
  }

  private static func appendDetailFields(of item: NSMenuItem, to fields: inout [String]) {
    if !item.keyEquivalent.isEmpty { fields.append(keyEquivalent(for: item)) }
    if item.isHidden { fields.append("hidden") }
    if !item.isEnabled { fields.append("disabled") }
    appendState(of: item, to: &fields)
    if let representedObject = item.representedObject {
      fields.append("rep=" + representation(of: representedObject))
    }
    appendAction(of: item, to: &fields)
    if hasAppImage(item) { fields.append("img") }
    if item.submenu != nil { fields.append("▸") }
  }

  private static func appendState(of item: NSMenuItem, to fields: inout [String]) {
    switch item.state {
    case .on: fields.append("state=on")
    case .mixed: fields.append("state=mixed")
    default: break
    }
  }

  private static func appendAction(of item: NSMenuItem, to fields: inout [String]) {
    guard let action = item.action else { return }
    let selector = NSStringFromSelector(action)
    // AppKit assigns this selector to every item that owns a submenu.
    if selector != "submenuAction:" { fields.append("action=" + selector) }
  }

  private static func title(for item: NSMenuItem) -> String {
    if let view = item.view {
      return "[view: \(labelText(in: view))]"
    }
    let raw = item.attributedTitle?.string ?? item.title
    return
      raw
      .replacingOccurrences(of: "\n", with: " ⏎ ")
      .replacingOccurrences(of: "\u{FFFC}", with: "◉")
  }

  private static func labelText(in view: NSView) -> String {
    if let field = view as? NSTextField, !field.stringValue.isEmpty { return field.stringValue }
    return view.subviews.map { labelText(in: $0) }.filter { !$0.isEmpty }.joined(separator: " ")
  }

  /// AppKit supplies default images for some standard actions. The app marks
  /// its own images visible through `NSMenuItem.visibleImage`.
  private static func hasAppImage(_ item: NSMenuItem) -> Bool {
    guard item.image != nil else { return false }
    if #available(macOS 27.0, *) {
      return item.preferredImageVisibility == .visible
    }
    return true
  }

  private static func keyEquivalent(for item: NSMenuItem) -> String {
    let modifiers = item.keyEquivalentModifierMask
    var result = ""
    if modifiers.contains(.control) { result += "⌃" }
    if modifiers.contains(.option) { result += "⌥" }
    if modifiers.contains(.shift) { result += "⇧" }
    if modifiers.contains(.command) { result += "⌘" }

    let key = item.keyEquivalent
    if key.count == 1, key.rangeOfCharacter(from: .letters) != nil {
      result += key.uppercased()
    } else {
      result += key
    }
    return result
  }

  private static func representation(of value: Any) -> String {
    if let string = value as? String { return "\"\(string)\"" }
    if let duration = value as? TimeInterval { return String(duration) }
    if let action = value as? DomainMenuAction {
      let duration = action.duration.map { String($0) } ?? "nil"
      return "{domain=\"\(action.domain)\", duration=\(duration), source=\(action.source)}"
    }
    if let browser = value as? Browser { return String(describing: browser) }
    if let pane = value as? PermissionSettingsPane { return String(describing: pane) }
    return String(describing: value)
  }
}

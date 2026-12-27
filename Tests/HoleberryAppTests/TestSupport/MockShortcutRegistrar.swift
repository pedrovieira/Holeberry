import KeyboardShortcuts

@MainActor
final class MockShortcutRegistrar: ShortcutRegistering {
  private var handlers: [KeyboardShortcuts.Name: [() -> Void]] = [:]
  private var assignedNames = Set<KeyboardShortcuts.Name>()

  func onKeyDown(for name: KeyboardShortcuts.Name, action: @escaping () -> Void) {
    handlers[name, default: []].append(action)
  }

  func reset(_ name: KeyboardShortcuts.Name) {
    assignedNames.remove(name)
  }

  func removeHandler(for name: KeyboardShortcuts.Name) {
    handlers.removeValue(forKey: name)
  }

  func assign(_ name: KeyboardShortcuts.Name) {
    assignedNames.insert(name)
  }

  func press(_ name: KeyboardShortcuts.Name) {
    guard assignedNames.contains(name) else { return }
    for handler in handlers[name] ?? [] {
      handler()
    }
  }
}

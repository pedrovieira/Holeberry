import KeyboardShortcuts

@MainActor
protocol ShortcutRegistering {
  func onKeyDown(for name: KeyboardShortcuts.Name, action: @escaping () -> Void)
  func reset(_ name: KeyboardShortcuts.Name)
  func removeHandler(for name: KeyboardShortcuts.Name)
}

struct LiveShortcutRegistrar: ShortcutRegistering {
  func onKeyDown(for name: KeyboardShortcuts.Name, action: @escaping () -> Void) {
    KeyboardShortcuts.onKeyDown(for: name, action: action)
  }

  func reset(_ name: KeyboardShortcuts.Name) {
    KeyboardShortcuts.reset(name)
  }

  func removeHandler(for name: KeyboardShortcuts.Name) {
    KeyboardShortcuts.removeHandler(for: name)
  }
}

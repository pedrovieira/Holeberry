import Testing

@MainActor
@Suite("Durations settings view")
struct DurationsSettingsViewTests {
  @Test("shortcut badge follows the duration menu shortcut")
  func shortcutBadge() {
    #expect(DurationsSettingsView.shortcutBadge(at: 0) == "⌘1")
    #expect(DurationsSettingsView.shortcutBadge(at: 8) == "⌘9")
    #expect(DurationsSettingsView.shortcutBadge(at: 9) == "⌘0")
    #expect(DurationsSettingsView.shortcutBadge(at: 10).isEmpty)
  }
}

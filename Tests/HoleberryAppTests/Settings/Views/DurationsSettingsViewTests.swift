import Testing

@Suite("Durations settings view")
struct DurationsSettingsViewTests {
  @Test("shortcut badge follows the duration menu shortcut")
  func shortcutBadge() {
    #expect(
      DurationsSettingsView.shortcutBadge(at: 0)
        == DurationMenuShortcut.durationDigit("1").displayString
    )
    #expect(
      DurationsSettingsView.shortcutBadge(at: 8)
        == DurationMenuShortcut.durationDigit("9").displayString
    )
    #expect(
      DurationsSettingsView.shortcutBadge(at: 9)
        == DurationMenuShortcut.durationDigit("0").displayString
    )
    #expect(DurationsSettingsView.shortcutBadge(at: 10).isEmpty)
  }
}

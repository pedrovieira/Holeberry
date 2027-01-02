import Testing

@Suite("Settings tabs")
struct SettingsTabTests {
  @Test("tabs keep their order and titles")
  func orderAndTitles() {
    #expect(
      SettingsTab.allCases == [
        .servers, .defaults, .ai, .durations, .shortcuts, .notifications, .about
      ]
    )
    #expect(
      SettingsTab.allCases.map(\.rawValue) == [
        "Servers", "General", "AI", "Durations", "Shortcuts", "Notifications", "About"
      ]
    )
  }
}

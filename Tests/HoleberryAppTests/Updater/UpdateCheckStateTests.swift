import Testing

@Suite("Update check state")
struct UpdateCheckStateTests {
  @Test(
    "The updater flags map to one state",
    arguments: [
      (true, false, UpdateCheckState.ready),
      (true, true, .ready),
      (false, true, .checking),
      (false, false, .unavailable)
    ]
  )
  func mapsUpdaterFlags(canCheck: Bool, inSession: Bool, expected: UpdateCheckState) {
    #expect(UpdateCheckState(canCheckForUpdates: canCheck, sessionInProgress: inSession) == expected)
  }
}

import HoleberryCore
import Testing

@Suite("Agent install row")
struct AgentInstallRowTests {
  @Test("Not installed offers install")
  func notInstalled() {
    let row = AgentInstallRow(state: .notInstalled, isBusy: false)

    #expect(row.status == "Not installed")
    #expect(row.buttonTitle == "Install…")
    #expect(row.isButtonEnabled)
  }

  @Test("Installed offers remove")
  func installed() {
    let row = AgentInstallRow(state: .installed, isBusy: false)

    #expect(row.status == "Installed")
    #expect(row.buttonTitle == "Remove")
    #expect(row.isButtonEnabled)
  }

  @Test("Conflict shows the path and disables the button")
  func conflict() {
    let row = AgentInstallRow(state: .conflict(path: "/x"), isBusy: false)

    #expect(row.status == "Another file exists at /x")
    #expect(row.buttonTitle == "Install…")
    #expect(!row.isButtonEnabled)
  }

  @Test("Busy disables the button", arguments: [ManagedLinkState.notInstalled, .installed])
  func busy(state: ManagedLinkState) {
    let row = AgentInstallRow(state: state, isBusy: true)

    #expect(!row.isButtonEnabled)
  }
}

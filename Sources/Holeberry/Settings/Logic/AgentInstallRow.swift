import Foundation
import HoleberryCore

struct AgentInstallRow: Equatable {
  let status: String
  let buttonTitle: String
  let isButtonEnabled: Bool

  init(state: ManagedLinkState, isBusy: Bool) {
    switch state {
    case .notInstalled:
      status = String(localized: "Not installed")
      buttonTitle = String(localized: "Install…")
      isButtonEnabled = !isBusy
    case .installed:
      status = String(localized: "Installed")
      buttonTitle = String(localized: "Remove")
      isButtonEnabled = !isBusy
    case .conflict(let path):
      status = String(localized: "Another file exists at \(path)")
      buttonTitle = String(localized: "Install…")
      isButtonEnabled = false
    }
  }
}

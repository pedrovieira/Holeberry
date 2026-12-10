import Foundation
import HoleberryCore
import Testing

@Suite("Connection card model")
struct ConnectionCardLogicTests {
  private func config(
    label: String? = "Home",
    url: String = "http://pi.hole",
    version: ServerVersion = .v6,
    trust: ServerTrust? = nil
  ) -> ServerConfig {
    ServerConfig(label: label, url: url, version: version, trust: trust)
  }

  private func model(
    label: String? = "Home",
    url: String = "http://pi.hole",
    version: ServerVersion = .v6,
    trust: ServerTrust? = nil,
    state: ServerConnectionState?
  ) -> ConnectionCardView.Model {
    ConnectionCardView.Model(
      config: config(label: label, url: url, version: version, trust: trust),
      state: state
    )
  }

  // MARK: - Identity

  @Test("row 49: label, host, or an empty label")
  func displayName() {
    #expect(model(label: "Home", state: .healthy).displayName == "Home")
    #expect(model(label: nil, state: .healthy).displayName == "pi.hole")
    #expect(model(label: "", state: .healthy).displayName.isEmpty)
  }

  @Test("row 50: the host drops the port and keeps IPv6 brackets")
  func hostname() {
    #expect(model(url: "http://pi.hole:8080/pihole", state: .healthy).hostname == "pi.hole")
    #expect(model(url: "http://[fd00::1]", state: .healthy).hostname == "[fd00::1]")
    #expect(model(url: "not a url", state: .healthy).hostname == "not a url")
  }

  @Test("row 51: the version label follows the capabilities")
  func versionLabel() {
    #expect(model(version: .v5, state: .healthy).versionLabel == "v5")
    #expect(model(version: .v6, state: .healthy).versionLabel == "v6")
  }

  // MARK: - Status

  @Test("row 52: dot colour per state")
  func dotColor() {
    #expect(model(state: .healthy).dotColor == .healthy)
    #expect(model(state: .authError(reason: .totpRequired)).dotColor == .offline)
    #expect(model(state: .unreachable(lastSeen: nil)).dotColor == .inactive)
    #expect(model(state: nil).dotColor == .inactive)
  }

  @Test("row 53: a rejected certificate reads as offline")
  func dotColorCertificateRejected() {
    #expect(model(url: "https://pi.hole", state: .certificateRejected(lastSeen: nil)).dotColor == .offline)
  }

  @Test("row 54: only healthy pulses; three states are errors")
  func pulsingAndErrorStates() {
    #expect(model(state: .healthy).isPulsing)
    #expect(!model(state: .authError(reason: .totpRequired)).isPulsing)
    #expect(!model(state: .unreachable(lastSeen: nil)).isPulsing)
    #expect(!model(url: "https://pi.hole", state: .certificateRejected(lastSeen: nil)).isPulsing)
    #expect(!model(state: nil).isPulsing)

    #expect(!model(state: .healthy).isErrorState)
    #expect(!model(state: nil).isErrorState)
    #expect(model(state: .authError(reason: .totpRequired)).isErrorState)
    #expect(model(state: .unreachable(lastSeen: nil)).isErrorState)
    #expect(model(url: "https://pi.hole", state: .certificateRejected(lastSeen: nil)).isErrorState)
  }

  @Test("row 55: the fix action follows the state and the retry flag")
  func fixAction() {
    #expect(model(state: .authError(reason: .totpRequired)).fixAction(retryFailed: false) == .reauthenticate)
    #expect(model(state: .unreachable(lastSeen: nil)).fixAction(retryFailed: false) == .retry)
    #expect(model(state: .unreachable(lastSeen: nil)).fixAction(retryFailed: true) == .edit)
  }

  @Test("row 56: a rejected certificate asks for a new trust decision")
  func fixActionCertificate() {
    let rejected = model(url: "https://pi.hole", state: .certificateRejected(lastSeen: nil))
    #expect(rejected.fixAction(retryFailed: false) == .certificate)
    #expect(rejected.fixAction(retryFailed: true) == .certificate)
  }

  @Test("row 57: healthy and unknown servers fall through to re-auth")
  func fixActionFallthrough() {
    #expect(model(state: .healthy).fixAction(retryFailed: false) == .reauthenticate)
    #expect(model(state: nil).fixAction(retryFailed: false) == .reauthenticate)
  }

  @Test("row 58: retry failure sticks unless the retry succeeds")
  func retryTransitions() {
    #expect(ConnectionCardView.Model.retryFailed(after: .unreachable(lastSeen: nil)))
    #expect(ConnectionCardView.Model.retryFailed(after: .authError(reason: .rateLimited)))
    #expect(!ConnectionCardView.Model.retryFailed(after: .healthy))
  }

  // MARK: - Subtitle

  @Test("row 59: subtitle per state")
  func subtitle() {
    let lastSeen = Date(timeIntervalSince1970: 1_000)
    #expect(model(state: .authError(reason: .passwordMayHaveChanged)).subtitle == .authFailure(.passwordMayHaveChanged))
    #expect(model(state: .unreachable(lastSeen: nil)).subtitle == .unreachable(nil))
    #expect(model(state: .unreachable(lastSeen: lastSeen)).subtitle == .unreachable(lastSeen))
    #expect(model(state: .healthy).subtitle == .link(host: "pi.hole"))
    #expect(model(state: nil).subtitle == .link(host: "pi.hole"))
  }

  @Test("row 60: a rejected certificate carries its issue")
  func subtitleCertificate() {
    let changed = model(
      url: "https://pi.hole",
      trust: .pinned(sha256: "AB"),
      state: .certificateRejected(lastSeen: nil)
    )
    #expect(changed.subtitle == .certificate(.certificateChanged))

    let untrusted = model(url: "https://pi.hole", state: .certificateRejected(lastSeen: nil))
    #expect(untrusted.subtitle == .certificate(.certificateUntrusted))

    let redirect = model(url: "http://pi.hole", state: .certificateRejected(lastSeen: nil))
    #expect(redirect.subtitle == .certificate(.insecureRedirect))
  }

  @Test("row 62: the web UI URL appends without normalizing")
  func webUIURL() {
    #expect(model(url: "http://pi.hole", state: .healthy).webUIURL == "http://pi.hole/admin")
    #expect(model(url: "http://pi.hole/", state: .healthy).webUIURL == "http://pi.hole//admin")
  }
}

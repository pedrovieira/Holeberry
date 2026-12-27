import Foundation
import HoleberryCore
import HoleberryCoreTestSupport
import Testing

@MainActor
@Suite("Connection card copy")
struct ConnectionCardCopyTests {
  private let now = Date(timeIntervalSince1970: 2_000_000)
  private let english = Locale(identifier: "en_US")

  private func config(
    label: String? = "Home",
    url: String = "http://pi.hole",
    trust: ServerTrust? = nil
  ) -> ServerConfig {
    ServerConfig(label: label, url: url, version: .v6, trust: trust)
  }

  private func model(
    label: String? = "Home",
    url: String = "http://pi.hole",
    trust: ServerTrust? = nil,
    state: ServerConnectionState?
  ) -> ConnectionCardView.Model {
    ConnectionCardView.Model(config: config(label: label, url: url, trust: trust), state: state)
  }

  @Test("the unreachable subtitle without a last-seen date")
  func unreachableSubtitleWithoutLastSeen() {
    #expect(
      ConnectionCardView.unreachableSubtitle(lastSeen: nil, now: now, locale: english)
        == "Unreachable"
    )
  }

  @Test("the unreachable subtitle shows whole minutes")
  func unreachableSubtitleRelativeTime() {
    let threeMinutesAgo = now.addingTimeInterval(-3 * 60)
    #expect(
      ConnectionCardView.unreachableSubtitle(
        lastSeen: threeMinutesAgo,
        now: now,
        locale: english
      ) == "Unreachable · 3 min. ago"
    )
  }

  @Test("under a minute floors at one minute")
  func unreachableSubtitleFloorsMinutes() {
    let tenSecondsAgo = now.addingTimeInterval(-10)
    #expect(
      ConnectionCardView.unreachableSubtitle(
        lastSeen: tenSecondsAgo,
        now: now,
        locale: english
      ) == "Unreachable · 1 min. ago"
    )
  }

  @Test("a future date reads as future-relative")
  func unreachableSubtitleFuture() {
    let twoMinutesAhead = now.addingTimeInterval(2 * 60)
    #expect(
      ConnectionCardView.unreachableSubtitle(
        lastSeen: twoMinutesAhead,
        now: now,
        locale: english
      ) == "Unreachable · in 2 min."
    )
  }

  @Test("the card accessibility label follows the state")
  func accessibilityLabel() {
    #expect(
      ConnectionCardView.accessibilityLabel(
        for: model(state: .authError(reason: .passwordMayHaveChanged)),
        retryFailed: false
      ) == "Home, Password may have changed, button: Sign In Again…"
    )
    #expect(
      ConnectionCardView.accessibilityLabel(
        for: model(state: .unreachable(lastSeen: nil)),
        retryFailed: false
      ) == "Home, unreachable, button: Retry"
    )
    #expect(
      ConnectionCardView.accessibilityLabel(
        for: model(state: .unreachable(lastSeen: nil)),
        retryFailed: true
      ) == "Home, unreachable, button: Edit…"
    )
    #expect(
      ConnectionCardView.accessibilityLabel(for: model(state: .healthy), retryFailed: false)
        == "Home"
    )
    #expect(
      ConnectionCardView.accessibilityLabel(for: model(state: .healthy), retryFailed: true)
        == "Home"
    )
  }

  @Test("the card label names the fix button's action", arguments: [false, true])
  func accessibilityLabelMatchesFixButton(retryFailed: Bool) throws {
    let errors = [
      model(state: .authError(reason: .passwordMayHaveChanged)),
      model(
        url: "https://pi.hole",
        trust: .pinned(sha256: "AB"),
        state: .certificateRejected(lastSeen: nil)
      ),
      model(url: "https://pi.hole", state: .certificateRejected(lastSeen: nil)),
      model(state: .unreachable(lastSeen: nil))
    ]

    for error in errors {
      let expectedAction = try #require(
        ConnectionCardView.fixButtonTitle(for: error, retryFailed: retryFailed)
      )
      #expect(
        ConnectionCardView.accessibilityLabel(for: error, retryFailed: retryFailed)
          .hasSuffix("button: \(expectedAction)")
      )
    }
  }

  @Test("the certificate card label uses the issue copy")
  func accessibilityLabelCertificate() {
    let changed = model(
      url: "https://pi.hole",
      trust: .pinned(sha256: "AB"),
      state: .certificateRejected(lastSeen: nil)
    )
    #expect(
      ConnectionCardView.accessibilityLabel(for: changed, retryFailed: false)
        == "Home, Certificate changed, button: Trust New Certificate…"
    )
  }

  @Test("the fix button label is title plus name")
  func fixButtonAccessibilityLabel() {
    #expect(
      ConnectionCardView.fixButtonAccessibilityLabel(title: "Retry", name: "Home") == "Retry Home"
    )
  }

  @Test("the fix button title follows the action")
  func fixButtonTitle() {
    #expect(
      ConnectionCardView.fixButtonTitle(
        for: model(state: .authError(reason: .totpRequired)),
        retryFailed: false
      ) == "Sign In Again…"
    )
    #expect(
      ConnectionCardView.fixButtonTitle(
        for: model(state: .unreachable(lastSeen: nil)),
        retryFailed: false
      ) == "Retry"
    )
    #expect(
      ConnectionCardView.fixButtonTitle(
        for: model(state: .unreachable(lastSeen: nil)),
        retryFailed: true
      ) == "Edit…"
    )
    #expect(
      ConnectionCardView.fixButtonTitle(for: model(state: .healthy), retryFailed: false)
        == nil
    )
    #expect(ConnectionCardView.fixButtonTitle(for: model(state: nil), retryFailed: false) == nil)
  }

  @Test("the certificate fix button uses the issue action")
  func fixButtonTitleCertificate() {
    let changed = model(
      url: "https://pi.hole",
      trust: .pinned(sha256: "AB"),
      state: .certificateRejected(lastSeen: nil)
    )
    #expect(
      ConnectionCardView.fixButtonTitle(for: changed, retryFailed: false) == "Trust New Certificate…"
    )
  }

  @Test("an unpinned HTTPS certificate uses the issue copy")
  func certificateUntrustedCopy() {
    let state = ServerConnectionState.certificateRejected(lastSeen: nil)
    let issue: CertificateIssue = .certificateUntrusted
    #expect(CertificateIssue(config: config(url: "https://pi.hole"), state: state) == issue)

    let untrusted = model(url: "https://pi.hole", state: state)
    #expect(ConnectionCardView.fixButtonTitle(for: untrusted, retryFailed: false) == issue.cardActionTitle)
    #expect(
      ConnectionCardView.accessibilityLabel(for: untrusted, retryFailed: false)
        == "Home, \(issue.cardSubtitle), button: \(issue.cardActionTitle)"
    )
  }

  @Test("an untrusted redirect uses the redirect host copy and Edit action")
  func untrustedRedirectCopy() {
    let redirect = model(
      url: "https://pi.hole",
      trust: .pinned(sha256: "AB"),
      state: .certificateRejected(lastSeen: nil, host: "proxy.home")
    )
    let issue: CertificateIssue = .untrustedRedirect(host: "proxy.home")
    #expect(issue.cardSubtitle == "Untrusted redirect to proxy.home")
    #expect(issue.cardActionTitle == "Edit…")
    #expect(issue.menuBarActionTitle == "Untrusted Redirect — Open Settings…")
    #expect(ConnectionCardView.fixButtonTitle(for: redirect, retryFailed: false) == "Edit…")
    #expect(
      ConnectionCardView.accessibilityLabel(for: redirect, retryFailed: false)
        == "Home, Untrusted redirect to proxy.home, button: Edit…"
    )
    #expect(
      ConnectionCardView.accessibilityLabel(for: redirect, retryFailed: true)
        == "Home, Untrusted redirect to proxy.home, button: Edit…"
    )
  }

  @Test("an HTTP redirect uses the issue copy")
  func insecureRedirectCopy() {
    let state = ServerConnectionState.certificateRejected(lastSeen: nil)
    let issue: CertificateIssue = .insecureRedirect
    #expect(CertificateIssue(config: config(), state: state) == issue)

    let redirect = model(state: state)
    #expect(ConnectionCardView.fixButtonTitle(for: redirect, retryFailed: false) == issue.cardActionTitle)
    #expect(
      ConnectionCardView.accessibilityLabel(for: redirect, retryFailed: false)
        == "Home, \(issue.cardSubtitle), button: \(issue.cardActionTitle)"
    )
  }
}

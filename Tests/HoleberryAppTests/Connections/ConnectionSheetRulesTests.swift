import Foundation
import HoleberryCore
import HoleberryCoreTestSupport
import Testing

@Suite("Connection form rules")
struct ConnectionSheetRulesTests {
  private func config(label: String? = "Home", icon: String? = "star.fill") -> ServerConfig {
    ServerConfig(label: label, icon: icon, url: "http://pi.hole", version: .v6)
  }

  private func canSubmit(
    mode: SheetMode,
    url: String,
    credential: String = "",
    label: String = "",
    icon: String = "",
    isCreating: Bool = false
  ) -> Bool {
    ConnectionSheet.canSubmit(
      mode: mode,
      url: url,
      credential: credential,
      label: label,
      icon: icon,
      isCreating: isCreating
    )
  }

  @Test("accepts valid URLs after normalizing")
  func isValidURLAcceptsValidInput() {
    #expect(ConnectionSheet.isValidURL("http://pi.hole/admin/login/"))
    #expect(ConnectionSheet.isValidURL("  https://10.0.0.5:8443 "))
    #expect(ConnectionSheet.isValidURL("http://[fd00::1]"))
    #expect(ConnectionSheet.isValidURL("HTTP://PI.HOLE"))
    #expect(ConnectionSheet.isValidURL("http://pi.hole/?x=1"))
  }

  @Test("rejects missing schemes and invalid hosts")
  func isValidURLRejectsInvalidInput() {
    #expect(!ConnectionSheet.isValidURL(""))
    #expect(!ConnectionSheet.isValidURL("pi.hole"))
    #expect(!ConnectionSheet.isValidURL("192.168.1.2"))
    #expect(!ConnectionSheet.isValidURL("ftp://pi.hole"))
    #expect(!ConnectionSheet.isValidURL("http://"))
  }

  @Test("URL error only for a non-empty invalid URL outside creation")
  func hasURLError() {
    #expect(!ConnectionSheet.hasURLError(url: "", isCreating: false))
    #expect(!ConnectionSheet.hasURLError(url: "pi.hole", isCreating: true))
    #expect(ConnectionSheet.hasURLError(url: "pi.hole", isCreating: false))
  }

  @Test("add with a valid URL and empty credential can submit")
  func canSubmitAdd() {
    #expect(canSubmit(mode: .add(prefillURL: nil), url: "http://pi.hole"))
  }

  @Test("add and re-auth reject empty, blank, invalid or busy URLs")
  func canSubmitAddAndReauthRejectsBadURLs() {
    let modes: [SheetMode] = [
      .add(prefillURL: nil),
      .reauthenticate(config())
    ]

    for mode in modes {
      #expect(!canSubmit(mode: mode, url: ""))
      #expect(!canSubmit(mode: mode, url: "   "))
      #expect(!canSubmit(mode: mode, url: "pi.hole"))
      #expect(!canSubmit(mode: mode, url: "http://pi.hole", isCreating: true))
    }
  }

  @Test("re-auth needs no field change")
  func canSubmitReauthWithoutChanges() {
    let server = config()
    let mode = SheetMode.reauthenticate(server)

    #expect(
      canSubmit(
        mode: mode,
        url: mode.prefillURL,
        credential: "",
        label: mode.existingLabel ?? "",
        icon: mode.existingIcon ?? ""
      )
    )
  }

  @Test("edit with nothing changed cannot submit")
  func canSubmitEditWithoutChanges() {
    let mode = SheetMode.edit(config())
    #expect(
      !canSubmit(
        mode: mode,
        url: "http://pi.hole",
        label: "Home",
        icon: "star.fill"
      )
    )
  }

  @Test("edit with any changed field can submit")
  func canSubmitEditWithOneChange() {
    let mode = SheetMode.edit(config())

    #expect(
      canSubmit(
        mode: mode,
        url: "http://pi.hole",
        label: "New",
        icon: "star.fill"
      )
    )
    #expect(
      canSubmit(
        mode: mode,
        url: "http://pi.hole",
        label: "Home",
        icon: "moon.fill"
      )
    )
    #expect(
      canSubmit(
        mode: mode,
        url: "http://10.0.0.5",
        label: "Home",
        icon: "star.fill"
      )
    )
    #expect(
      canSubmit(
        mode: mode,
        url: "http://pi.hole",
        credential: "new",
        label: "Home",
        icon: "star.fill"
      )
    )
  }

  @Test("spaces or newlines around the stored URL are not a change")
  func canSubmitEditIgnoresSurroundingWhitespace() {
    let mode = SheetMode.edit(config())

    #expect(
      !canSubmit(
        mode: mode,
        url: " http://pi.hole ",
        label: "Home",
        icon: "star.fill"
      )
    )
    #expect(
      !canSubmit(
        mode: mode,
        url: "\nhttp://pi.hole\n",
        label: "Home",
        icon: "star.fill"
      )
    )
  }

  @Test("clearing a label counts as a change")
  func canSubmitEditWithClearedLabel() {
    let mode = SheetMode.edit(config(label: "Home"))
    #expect(
      canSubmit(
        mode: mode,
        url: "http://pi.hole",
        label: "",
        icon: "star.fill"
      )
    )
  }

  @Test("label limit is 20")
  func labelMaxLength() {
    #expect(ConnectionSheet.labelMaxLength == 20)
  }

  @Test("submitted label falls back to the generated label and truncates")
  func submittedLabel() {
    #expect(ConnectionSheet.submittedLabel(typed: "", generated: "silent-reef") == "silent-reef")
    #expect(ConnectionSheet.submittedLabel(typed: "  ", generated: "silent-reef") == "silent-reef")
    #expect(
      ConnectionSheet.submittedLabel(
        typed: String(repeating: "a", count: 25),
        generated: "silent-reef"
      ) == String(repeating: "a", count: 20)
    )

    let emoji = String(repeating: "🍓", count: 21)
    #expect(
      ConnectionSheet.submittedLabel(typed: emoji, generated: "silent-reef")
        == String(repeating: "🍓", count: 20)
    )
  }

  @Test("re-auth label keeps a nil label and does not trim")
  func reauthLabel() {
    let existing = String(repeating: "b", count: 25)
    #expect(
      ConnectionSheet.reauthLabel(typed: "", existing: existing)
        == String(repeating: "b", count: 20)
    )
    #expect(ConnectionSheet.reauthLabel(typed: "", existing: nil) == nil)
    #expect(ConnectionSheet.reauthLabel(typed: "  ", existing: "Home") == "  ")
  }

  @Test("an empty icon means no icon")
  func icon() {
    #expect(ConnectionSheet.icon("") == nil)
    #expect(ConnectionSheet.icon("star.fill") == "star.fill")
  }

  @Test("web UI URL adds the admin path")
  func webUIURL() {
    #expect(ConnectionSheet.webUIURL("http://pi.hole/admin/login") == "http://pi.hole/admin")
    #expect(ConnectionSheet.webUIURL("https://pi.hole:8443/") == "https://pi.hole:8443/admin")
  }
}

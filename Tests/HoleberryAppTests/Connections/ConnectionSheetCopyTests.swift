import Foundation
import HoleberryCore
import HoleberryCoreTestSupport
import Testing

@MainActor
@Suite("Connection sheet copy")
struct ConnectionSheetCopyTests {
  private let addMode = SheetMode.add(prefillURL: nil)
  private let editMode = SheetMode.edit(
    ServerConfig(label: "Home", url: "http://pi.hole", version: .v6)
  )
  private let reauthMode = SheetMode.reauthenticate(
    ServerConfig(label: "Home", url: "http://pi.hole", version: .v6)
  )

  @Test("add failure messages")
  func addFailureMessages() {
    #expect(
      ConnectionSheet.failureMessage(for: .failure(.timedOut), mode: addMode, url: "http://pi.hole")
        == "The server didn't respond. Check the address and try again."
    )
    #expect(
      ConnectionSheet.failureMessage(
        for: .failure(.failed(ServerError.unauthorized)),
        mode: addMode,
        url: "http://pi.hole"
      ) == "Couldn't sign in. Check your password or API token."
    )
    #expect(
      ConnectionSheet.failureMessage(for: .failure(.totpRequired), mode: addMode, url: "http://pi.hole")
        == "This Pi-hole uses two-factor authentication. Create an app password in its web interface and enter it here."
    )
    #expect(ConnectionSheet.isTOTP(.failure(.totpRequired)))
  }

  @Test("an HTTP add explains the HTTPS redirect")
  func addTLSUntrustedHTTP() {
    #expect(
      ConnectionSheet.failureMessage(
        for: .failure(.tlsUntrusted(host: nil)),
        mode: addMode,
        url: "http://pi.hole"
      )
        == "This server requires HTTPS. Enter its https:// address."
    )
  }

  @Test("an HTTPS add reports the changed certificate")
  func addTLSUntrustedHTTPS() {
    #expect(
      ConnectionSheet.failureMessage(
        for: .failure(.tlsUntrusted(host: nil)),
        mode: addMode,
        url: "https://pi.hole"
      ) == "The server certificate changed while adding. Try again."
    )
  }

  @Test("a TLS failure during add names a redirect host")
  func addTLSUntrustedRedirectHost() {
    let redirectMessage = "This address redirects to proxy.home, whose certificate isn't trusted."
    #expect(
      ConnectionSheet.failureMessage(
        for: .failure(.tlsUntrusted(host: "proxy.home")),
        mode: addMode,
        url: "https://pi.hole"
      ) == redirectMessage
    )
    #expect(
      ConnectionSheet.failureMessage(
        for: .failure(.tlsUntrusted(host: "proxy.home")),
        mode: addMode,
        url: "http://pi.hole"
      ) == redirectMessage
    )
    #expect(
      ConnectionSheet.failureMessage(
        for: .failure(.tlsUntrusted(host: "pi.hole")),
        mode: addMode,
        url: "http://pi.hole"
      ) == "This server requires HTTPS. Enter its https:// address."
    )
  }

  @Test("re-auth failure messages")
  func reauthFailureMessages() {
    #expect(
      ConnectionSheet.failureMessage(for: .failure(.timedOut), mode: reauthMode, url: "http://pi.hole")
        == "The server didn't respond. Try again."
    )
    #expect(
      ConnectionSheet.failureMessage(
        for: .failure(.failed(ServerError.unauthorized)),
        mode: reauthMode,
        url: "http://pi.hole"
      ) == "Couldn't sign in. Check your password or API token."
    )
    #expect(
      ConnectionSheet.failureMessage(
        for: .failure(.totpRequired),
        mode: reauthMode,
        url: "http://pi.hole"
      ) == "This Pi-hole uses two-factor authentication. Create an app password in its web interface and enter it here."
    )
    #expect(ConnectionSheet.isTOTP(.failure(.totpRequired)))
  }

  @Test("a refused update reports the update failure")
  func updateFailureMessage() {
    #expect(
      ConnectionSheet.failureMessage(
        for: .failure(.updateFailed),
        mode: editMode,
        url: "http://pi.hole"
      ) == "Couldn't save your changes. Try again."
    )
  }

  @Test("cancellation has no message and is not TOTP")
  func cancellationIsSilent() {
    #expect(ConnectionSheet.failureMessage(for: .cancelled, mode: addMode, url: "http://pi.hole") == nil)
    #expect(!ConnectionSheet.isTOTP(.cancelled))
  }

  @Test("sheet and submit titles")
  func titles() {
    #expect(ConnectionSheet.sheetTitle(for: addMode) == "Add Server")
    #expect(ConnectionSheet.sheetTitle(for: editMode) == "Edit Server")
    #expect(ConnectionSheet.sheetTitle(for: reauthMode) == "Sign In Again")
    #expect(ConnectionSheet.submitTitle(for: addMode) == "Add")
    #expect(ConnectionSheet.submitTitle(for: editMode) == "Save")
    #expect(ConnectionSheet.submitTitle(for: reauthMode) == "Sign In")
  }

  @Test("the probe timeout has its own message")
  func probeTimeoutMessage() {
    #expect(
      ConnectionSheet.failureMessage(
        for: .failure(.probeTimedOut),
        mode: addMode,
        url: "http://pi.hole"
      ) == "The server didn't respond. Check the address and try again."
    )
  }

  @Test("a failed result uses the error description in every mode")
  func probeFailurePrefix() {
    #expect(
      ConnectionSheet.failureMessage(
        for: .failure(.failed(ServerError.unauthorized)),
        mode: addMode,
        url: "http://pi.hole"
      ) == "Couldn't sign in. Check your password or API token."
    )
    #expect(
      ConnectionSheet.failureMessage(
        for: .failure(.failed(ServerError.unauthorized)),
        mode: editMode,
        url: "http://pi.hole"
      ) == "Couldn't sign in. Check your password or API token."
    )
  }

  @Test("the TOTP state shows the web UI and cancel buttons")
  func totpButtons() {
    #expect(ConnectionSheet.openWebUIButtonTitle == "Open Pi-hole Web UI")
    #expect(ConnectionSheet.cancelButtonTitle == "Cancel")
  }
}

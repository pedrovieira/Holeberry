import Foundation
import HoleberryCore
import Testing

@MainActor
@Suite("Connection sheet copy")
struct ConnectionSheetCopyTests {
  private let addMode = ConnectionFormMode.add(prefillURL: nil)
  private let editMode = ConnectionFormMode.edit(
    ServerConfig(label: "Home", url: "http://pi.hole", version: .v6)
  )
  private let reauthMode = ConnectionFormMode.reauthenticate(
    ServerConfig(label: "Home", url: "http://pi.hole", version: .v6)
  )

  @Test("row 39: add failure messages")
  func addFailureMessages() {
    #expect(
      ConnectionSheet.failureMessage(for: .failure(.timedOut), mode: addMode, url: "http://pi.hole")
        == "Creation failed. Timed out (10s)"
    )
    #expect(
      ConnectionSheet.failureMessage(
        for: .failure(.failed(ServerError.unauthorized)),
        mode: addMode,
        url: "http://pi.hole"
      ) == "Creation failed: Authentication failed. Check your credential."
    )
    #expect(
      ConnectionSheet.failureMessage(for: .failure(.totpRequired), mode: addMode, url: "http://pi.hole")
        == "Your Pi-hole uses TOTP. Create an Application Password in the web UI and use it here."
    )
    #expect(ConnectionSheet.isTOTP(.failure(.totpRequired)))
  }

  @Test("row 40: an HTTP add explains the HTTPS redirect")
  func addTLSUntrustedHTTP() {
    #expect(
      ConnectionSheet.failureMessage(
        for: .failure(.tlsUntrusted),
        mode: addMode,
        url: "http://pi.hole"
      )
        == "This server redirects to HTTPS, and macOS does not trust its certificate. "
        + "Use the server's https:// address instead."
    )
  }

  @Test("row 41: an HTTPS add reports the changed certificate")
  func addTLSUntrustedHTTPS() {
    #expect(
      ConnectionSheet.failureMessage(
        for: .failure(.tlsUntrusted),
        mode: addMode,
        url: "https://pi.hole"
      ) == "The server certificate changed while adding. Try again."
    )
  }

  @Test("row 42: re-auth failure messages")
  func reauthFailureMessages() {
    #expect(
      ConnectionSheet.failureMessage(for: .failure(.timedOut), mode: reauthMode, url: "http://pi.hole")
        == "Re-authentication failed. Timed out (10s)"
    )
    #expect(
      ConnectionSheet.failureMessage(
        for: .failure(.failed(ServerError.unauthorized)),
        mode: reauthMode,
        url: "http://pi.hole"
      ) == "Re-authentication failed: Authentication failed. Check your credential."
    )
    #expect(
      ConnectionSheet.failureMessage(
        for: .failure(.totpRequired),
        mode: reauthMode,
        url: "http://pi.hole"
      ) == "Your Pi-hole uses TOTP. Create an Application Password in the web UI and use it here."
    )
    #expect(ConnectionSheet.isTOTP(.failure(.totpRequired)))
  }

  @Test("row 43: a refused update reports the update failure")
  func updateFailureMessage() {
    #expect(
      ConnectionSheet.failureMessage(
        for: .failure(.updateFailed),
        mode: editMode,
        url: "http://pi.hole"
      ) == "Update failed. Could not save the server changes. Try again."
    )
  }

  @Test("row 44: cancellation has no message and is not TOTP")
  func cancellationIsSilent() {
    #expect(ConnectionSheet.failureMessage(for: .cancelled, mode: addMode, url: "http://pi.hole") == nil)
    #expect(!ConnectionSheet.isTOTP(.cancelled))
  }

  @Test("row 45: sheet and submit titles")
  func titles() {
    #expect(ConnectionSheet.sheetTitle(for: addMode) == "New Connection")
    #expect(ConnectionSheet.sheetTitle(for: editMode) == "Edit Connection")
    #expect(ConnectionSheet.sheetTitle(for: reauthMode) == "Re-authenticate")
    #expect(ConnectionSheet.submitTitle(for: addMode) == "Create")
    #expect(ConnectionSheet.submitTitle(for: editMode) == "Update")
    #expect(ConnectionSheet.submitTitle(for: reauthMode) == "Re-authenticate")
  }

  @Test("row 46: the probe timeout has its own message")
  func probeTimeoutMessage() {
    #expect(
      ConnectionSheet.failureMessage(
        for: .failure(.probeTimedOut),
        mode: addMode,
        url: "http://pi.hole"
      ) == "Timed out checking the server certificate (8s)."
    )
  }

  @Test("row 47: the probe failure prefix follows the mode")
  func probeFailurePrefix() {
    #expect(
      ConnectionSheet.failureMessage(
        for: .failure(.failed(ServerError.unauthorized)),
        mode: addMode,
        url: "http://pi.hole"
      ) == "Creation failed: Authentication failed. Check your credential."
    )
    #expect(
      ConnectionSheet.failureMessage(
        for: .failure(.failed(ServerError.unauthorized)),
        mode: editMode,
        url: "http://pi.hole"
      ) == "Update failed: Authentication failed. Check your credential."
    )
  }

  @Test("row 48: the TOTP state shows the web UI and cancel buttons")
  func totpButtons() {
    #expect(ConnectionSheet.openWebUIButtonTitle == "Open Pi-hole Web UI")
    #expect(ConnectionSheet.cancelButtonTitle == "Cancel")
  }
}

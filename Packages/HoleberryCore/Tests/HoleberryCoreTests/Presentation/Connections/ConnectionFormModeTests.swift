import Foundation
import Testing

@testable import HoleberryCore

@Suite("Connection form mode")
struct ConnectionFormModeTests {
  private func config(label: String? = "Home", icon: String? = "star.fill") -> ServerConfig {
    ServerConfig(label: label, icon: icon, url: "http://pi.hole:8080/pihole", version: .v6)
  }

  @Test("row 1: each mode has a stable id")
  func id() {
    #expect(ConnectionFormMode.add(prefillURL: nil).id == "add")
    #expect(ConnectionFormMode.edit(config()).id == "edit")
    #expect(ConnectionFormMode.reauthenticate(config()).id == "reauthenticate")
  }

  @Test("row 2: prefillURL by mode")
  func prefillURL() {
    #expect(ConnectionFormMode.add(prefillURL: nil).prefillURL.isEmpty)
    #expect(ConnectionFormMode.add(prefillURL: "http://10.0.0.5").prefillURL == "http://10.0.0.5")
    #expect(ConnectionFormMode.edit(config()).prefillURL == "http://pi.hole:8080/pihole")
    #expect(ConnectionFormMode.edit(config(), prefillURL: "https://10.0.0.5").prefillURL == "https://10.0.0.5")
    #expect(ConnectionFormMode.reauthenticate(config()).prefillURL == "http://pi.hole:8080/pihole")
  }

  @Test("row 3: existing label and icon by mode")
  func existingLabelAndIcon() {
    let add = ConnectionFormMode.add(prefillURL: nil)
    #expect(add.existingLabel == nil)
    #expect(add.existingIcon == nil)

    let edit = ConnectionFormMode.edit(config())
    #expect(edit.existingLabel == "Home")
    #expect(edit.existingIcon == "star.fill")

    let reauthenticate = ConnectionFormMode.reauthenticate(config())
    #expect(reauthenticate.existingLabel == "Home")
    #expect(reauthenticate.existingIcon == nil)
  }

  @Test("edit mode exposes its saved server")
  func editingServer() {
    let server = config()
    #expect(ConnectionFormMode.edit(server).editingServer == server)
    #expect(ConnectionFormMode.add(prefillURL: nil).editingServer == nil)
    #expect(ConnectionFormMode.reauthenticate(server).editingServer == nil)
  }

  @Test("row 18: add and re-auth assume a stored credential")
  func hasStoredCredentialForAddAndReauth() {
    var readIDs: [UUID] = []

    let add = ConnectionFormMode.add(prefillURL: nil)
    #expect(
      add.hasStoredCredential { id in
        readIDs.append(id)
        return false
      })

    let reauthenticate = ConnectionFormMode.reauthenticate(config())
    #expect(
      reauthenticate.hasStoredCredential { id in
        readIDs.append(id)
        return false
      })

    #expect(readIDs.isEmpty)
  }

  @Test("row 18: edit returns the stored-credential read")
  func hasStoredCredentialForEdit() {
    let server = config()
    var readIDs: [UUID] = []

    let edit = ConnectionFormMode.edit(server)
    #expect(
      edit.hasStoredCredential { id in
        readIDs.append(id)
        return true
      })
    #expect(readIDs == [server.id])
    #expect(edit.hasStoredCredential { _ in false } == false)
  }
}

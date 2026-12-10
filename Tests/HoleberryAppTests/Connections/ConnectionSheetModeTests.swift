import Foundation
import HoleberryCore
import Testing

@Suite("Connection form mode")
struct SheetModeTests {
  private func config(label: String? = "Home", icon: String? = "star.fill") -> ServerConfig {
    ServerConfig(label: label, icon: icon, url: "http://pi.hole:8080/pihole", version: .v6)
  }

  @Test("row 1: each mode has a stable id")
  func id() {
    #expect(SheetMode.add(prefillURL: nil).id == "add")
    #expect(SheetMode.edit(config()).id == "edit")
    #expect(SheetMode.reauthenticate(config()).id == "reauthenticate")
  }

  @Test("row 2: prefillURL by mode")
  func prefillURL() {
    #expect(SheetMode.add(prefillURL: nil).prefillURL.isEmpty)
    #expect(SheetMode.add(prefillURL: "http://10.0.0.5").prefillURL == "http://10.0.0.5")
    #expect(SheetMode.edit(config()).prefillURL == "http://pi.hole:8080/pihole")
    #expect(SheetMode.edit(config(), prefillURL: "https://10.0.0.5").prefillURL == "https://10.0.0.5")
    #expect(SheetMode.reauthenticate(config()).prefillURL == "http://pi.hole:8080/pihole")
  }

  @Test("row 3: existing label and icon by mode")
  func existingLabelAndIcon() {
    let add = SheetMode.add(prefillURL: nil)
    #expect(add.existingLabel == nil)
    #expect(add.existingIcon == nil)

    let edit = SheetMode.edit(config())
    #expect(edit.existingLabel == "Home")
    #expect(edit.existingIcon == "star.fill")

    let reauthenticate = SheetMode.reauthenticate(config())
    #expect(reauthenticate.existingLabel == "Home")
    #expect(reauthenticate.existingIcon == nil)
  }

  @Test("edit mode exposes its saved server")
  func editingServer() {
    let server = config()
    #expect(SheetMode.edit(server).editingServer == server)
    #expect(SheetMode.add(prefillURL: nil).editingServer == nil)
    #expect(SheetMode.reauthenticate(server).editingServer == nil)
  }

  @Test("row 18: add and re-auth assume a stored credential")
  func hasStoredCredentialForAddAndReauth() {
    var readIDs: [UUID] = []

    let add = SheetMode.add(prefillURL: nil)
    #expect(
      add.hasStoredCredential { id in
        readIDs.append(id)
        return false
      })

    let reauthenticate = SheetMode.reauthenticate(config())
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

    let edit = SheetMode.edit(server)
    #expect(
      edit.hasStoredCredential { id in
        readIDs.append(id)
        return true
      })
    #expect(readIDs == [server.id])
    #expect(edit.hasStoredCredential { _ in false } == false)
  }
}

import Testing

@Suite("Browser tab settings copy")
struct BrowserTabSettingsCopyTests {
  @Test("permission text includes files and folders only when it applies")
  func permissionRequirementText() {
    #expect(
      BrowserTabSettingsCopy.permissionRequirementText(filesAndFoldersPermissionApplies: false)
        == "May require Automation permission to read the current browser tab."
    )
    #expect(
      BrowserTabSettingsCopy.permissionRequirementText(filesAndFoldersPermissionApplies: true)
        == "May require Automation or \"Files and Folders\" permission to read the current browser tab."
    )
  }
}

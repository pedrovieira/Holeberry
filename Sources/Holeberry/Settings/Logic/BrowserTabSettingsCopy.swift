/// Copy for the browser tab settings section.
enum BrowserTabSettingsCopy {
  /// The sentence about which permission browser tab unblocking may require.
  static func permissionRequirementText(filesAndFoldersPermissionApplies: Bool) -> String {
    var prefixText = "May require Automation"

    if filesAndFoldersPermissionApplies {
      prefixText += " or \"Files and Folders\""
    }

    return prefixText + " permission to read the current browser tab."
  }
}

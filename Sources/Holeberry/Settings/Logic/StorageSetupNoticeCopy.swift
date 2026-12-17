import HoleberryCore

/// Copy and pane visibility for the storage setup notice.
enum StorageSetupNoticeCopy {
  static func message(for status: AppStorageStartupStatus) -> String {
    switch status {
    case .legacy:
      return "Widgets are unavailable. Quit and reopen Holeberry to retry."
    case .recovery, .shared:
      return "Connections could not be loaded. Quit and reopen Holeberry to retry."
    }
  }

  static func showsConnectionList(for status: AppStorageStartupStatus) -> Bool {
    status != .recovery
  }

  static func showsNotice(for status: AppStorageStartupStatus) -> Bool {
    status != .shared
  }
}

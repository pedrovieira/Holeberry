import HoleberryCore
import Testing

@Suite("Storage setup notice copy")
struct StorageSetupNoticeCopyTests {
  @Test("each status has its message")
  func message() {
    #expect(
      StorageSetupNoticeCopy.message(for: .legacy)
        == "Widgets are unavailable. Quit and reopen Holeberry to retry."
    )
    #expect(
      StorageSetupNoticeCopy.message(for: .recovery)
        == "Connections could not be loaded. Quit and reopen Holeberry to retry."
    )
    #expect(
      StorageSetupNoticeCopy.message(for: .shared)
        == "Connections could not be loaded. Quit and reopen Holeberry to retry."
    )
  }

  @Test("servers pane visibility follows the storage status")
  func visibility() {
    #expect(StorageSetupNoticeCopy.showsConnectionList(for: .shared))
    #expect(!StorageSetupNoticeCopy.showsNotice(for: .shared))

    #expect(StorageSetupNoticeCopy.showsConnectionList(for: .legacy))
    #expect(StorageSetupNoticeCopy.showsNotice(for: .legacy))

    #expect(!StorageSetupNoticeCopy.showsConnectionList(for: .recovery))
    #expect(StorageSetupNoticeCopy.showsNotice(for: .recovery))
  }
}

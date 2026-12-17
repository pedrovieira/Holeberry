import Foundation
import Testing

@testable import HoleberryCore

@Suite("LiveProcessOpenFileLister")
struct LiveProcessOpenFileListerTests {
  @Test("lists a lock file the current process holds open")
  func listsOpenLockFile() throws {
    let directory = FileManager.default.temporaryDirectory
      .appendingPathComponent("HoleberryOpenFiles-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: directory) }

    let lockURL = directory.appendingPathComponent(".parentlock")
    try Data().write(to: lockURL)
    let handle = try FileHandle(forReadingFrom: lockURL)
    defer { try? handle.close() }

    let paths = try LiveProcessOpenFileLister().openFilePaths(processIdentifier: getpid())
    let suffix = "/\(directory.lastPathComponent)/.parentlock"

    #expect(paths.contains { $0.hasSuffix(suffix) })
  }

  @Test("a process identifier that does not exist throws")
  func missingProcessThrows() {
    #expect(throws: POSIXError.self) {
      try LiveProcessOpenFileLister().openFilePaths(processIdentifier: Int32.max)
    }
  }
}

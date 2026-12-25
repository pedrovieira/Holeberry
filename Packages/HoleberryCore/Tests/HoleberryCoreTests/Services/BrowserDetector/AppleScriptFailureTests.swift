import Foundation
import Testing

@testable import HoleberryCore

@Suite("AppleScript failure classification")
struct AppleScriptFailureTests {
  @Test("Permission denied (-1743)")
  func permissionDenied() {
    let failure = AppleScriptFailure(result: nil, error: [NSAppleScript.errorNumber: -1743])
    #expect(failure == .permissionDenied)
  }

  @Test("Run error keeps the error number", arguments: [-1728, -2741, -600])
  func runError(number: Int) {
    let failure = AppleScriptFailure(result: nil, error: [NSAppleScript.errorNumber: number])
    #expect(failure == .runError(number: number))
  }

  @Test("Missing error number uses -1")
  func missingNumber() {
    let failure = AppleScriptFailure(result: nil, error: [NSAppleScript.errorMessage: "x"])
    #expect(failure == .runError(number: -1))
  }

  @Test("No result and no error is noResult")
  func noResult() {
    let failure = AppleScriptFailure(result: nil, error: nil)
    #expect(failure == .noResult)
  }

  @Test("Error wins over result")
  func errorWinsOverResult() {
    let failure = AppleScriptFailure(
      result: NSAppleEventDescriptor(string: "x"),
      error: [NSAppleScript.errorNumber: -1743])
    #expect(failure == .permissionDenied)
  }

  @Test("Success returns nil")
  func success() {
    let failure = AppleScriptFailure(result: NSAppleEventDescriptor(string: "x"), error: nil)
    #expect(failure == nil)
  }

  @Test("Success without string returns nil")
  func successWithoutString() {
    let failure = AppleScriptFailure(result: NSAppleEventDescriptor.list(), error: nil)
    #expect(failure == nil)
  }
}

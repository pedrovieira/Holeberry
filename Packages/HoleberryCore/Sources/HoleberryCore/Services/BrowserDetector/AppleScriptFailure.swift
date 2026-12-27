import Foundation

enum AppleScriptFailure: Equatable {
  case permissionDenied
  case runError(number: Int)
  case noResult

  /// Returns `nil` when the script succeeded.
  init?(result: NSAppleEventDescriptor?, error: NSDictionary?) {
    if let error {
      let number = (error[NSAppleScript.errorNumber] as? Int) ?? -1
      self = number == -1743 ? .permissionDenied : .runError(number: number)
      return
    }

    guard result == nil else { return nil }
    self = .noResult
  }
}

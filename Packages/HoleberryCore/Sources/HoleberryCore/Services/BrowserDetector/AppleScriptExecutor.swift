import Foundation

/// Abstracts `NSAppleScript` execution so it can be mocked in tests.
public protocol AppleScriptExecutor: Sendable {
  /// Compiles and executes the AppleScript source.
  /// - Returns: A tuple of (result descriptor, error dictionary). A compile
  ///   or run error returns a `nil` result plus an error dictionary. Both are
  ///   `nil` only if the script object could not be created.
  func execute(_ source: String) -> (result: NSAppleEventDescriptor?, error: NSDictionary?)
}

/// The live implementation that uses `NSAppleScript` to compile and run scripts.
public struct LiveAppleScriptExecutor: AppleScriptExecutor {
  public init() {}

  public func execute(_ source: String) -> (result: NSAppleEventDescriptor?, error: NSDictionary?) {
    let appleScript = NSAppleScript(source: source)
    var error: NSDictionary?
    let result = appleScript?.executeAndReturnError(&error)
    return (result, error)
  }
}

import Foundation
import HoleberryCore

public final class MockAppleScriptExecutor: AppleScriptExecutor {
  public var stubbedResult: NSAppleEventDescriptor?
  public var stubbedError: NSDictionary?
  public private(set) var executeCallCount = 0
  public private(set) var lastSource: String?

  public init() {}

  public func execute(_ source: String) -> (result: NSAppleEventDescriptor?, error: NSDictionary?) {
    executeCallCount += 1
    lastSource = source
    return (stubbedResult, stubbedError)
  }
}

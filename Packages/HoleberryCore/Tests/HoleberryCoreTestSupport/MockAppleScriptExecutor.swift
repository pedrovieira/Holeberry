import Foundation
import HoleberryCore

public final class MockAppleScriptExecutor: AppleScriptExecutor, @unchecked Sendable {
  private let lock = NSLock()
  private var stubbedResultStorage: NSAppleEventDescriptor?
  private var stubbedErrorStorage: NSDictionary?
  private var executeCallCountStorage = 0
  private var lastSourceStorage: String?

  public init() {}

  public var stubbedResult: NSAppleEventDescriptor? {
    get { lock.withLock { stubbedResultStorage } }
    set { lock.withLock { stubbedResultStorage = newValue } }
  }

  public var stubbedError: NSDictionary? {
    get { lock.withLock { stubbedErrorStorage } }
    set { lock.withLock { stubbedErrorStorage = newValue } }
  }

  public var executeCallCount: Int {
    lock.withLock { executeCallCountStorage }
  }

  public var lastSource: String? {
    lock.withLock { lastSourceStorage }
  }

  public func execute(_ source: String) -> (result: NSAppleEventDescriptor?, error: NSDictionary?) {
    lock.withLock {
      executeCallCountStorage += 1
      lastSourceStorage = source
      return (stubbedResultStorage, stubbedErrorStorage)
    }
  }
}

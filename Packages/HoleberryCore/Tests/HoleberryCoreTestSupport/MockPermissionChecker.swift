import Foundation
import HoleberryCore

public final class MockPermissionChecker: PermissionChecker, @unchecked Sendable {
  private let lock = NSLock()
  private var stubbedPermissionStorage: AutomationPermission = .allowed
  private var checkPermissionCallCountStorage = 0
  private var lastBundleIDStorage: String?
  private var lastAskUserIfNeededStorage: Bool?
  private var lastCalledOnMainThreadStorage: Bool?

  public init() {}

  public var stubbedPermission: AutomationPermission {
    get { lock.withLock { stubbedPermissionStorage } }
    set { lock.withLock { stubbedPermissionStorage = newValue } }
  }

  public var checkPermissionCallCount: Int {
    lock.withLock { checkPermissionCallCountStorage }
  }

  public var lastBundleID: String? {
    lock.withLock { lastBundleIDStorage }
  }

  public var lastAskUserIfNeeded: Bool? {
    lock.withLock { lastAskUserIfNeededStorage }
  }

  public var lastCalledOnMainThread: Bool? {
    lock.withLock { lastCalledOnMainThreadStorage }
  }

  public func checkPermission(for bundleID: String, askUserIfNeeded: Bool) -> AutomationPermission {
    lock.withLock {
      checkPermissionCallCountStorage += 1
      lastBundleIDStorage = bundleID
      lastAskUserIfNeededStorage = askUserIfNeeded
      lastCalledOnMainThreadStorage = Thread.isMainThread
      return stubbedPermissionStorage
    }
  }
}

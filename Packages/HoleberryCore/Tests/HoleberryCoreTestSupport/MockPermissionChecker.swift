import Foundation
import HoleberryCore

public final class MockPermissionChecker: PermissionChecker {
  public var stubbedPermission: AutomationPermission = .allowed
  public private(set) var checkPermissionCallCount = 0
  public private(set) var lastBundleID: String?
  public private(set) var lastAskUserIfNeeded: Bool?

  public init() {}

  public func checkPermission(for bundleID: String, askUserIfNeeded: Bool) -> AutomationPermission {
    checkPermissionCallCount += 1
    lastBundleID = bundleID
    lastAskUserIfNeeded = askUserIfNeeded
    return stubbedPermission
  }
}

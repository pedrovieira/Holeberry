import Foundation
import HoleberryCore

/// Configurable mock implementing `LocalIPAddressProviding` with a stubbed IP address.
public final class MockLocalIPAddressResolver: LocalIPAddressProviding, @unchecked Sendable {
  public var stubbedIP: String?

  public init() {}

  public func localIPAddress() -> String? {
    stubbedIP
  }
}

import Foundation
import HoleberryCore

/// Configurable mock implementing `EffectiveDNSServerProviding` with a stubbed server list.
public final class MockEffectiveDNSServerResolver: EffectiveDNSServerProviding, @unchecked Sendable {
  public var stubbedServers: [String] = []

  public init() {}

  public func effectiveDNSServers() -> [String] {
    stubbedServers
  }
}

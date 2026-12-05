import Foundation

@testable import HoleberryCore

/// Records every version a `ServerLifecycleCoordinator` asks the factory for,
/// and returns the same configurable policy each time.
final class SpyDomainUnblockPolicyFactory: DomainUnblockPolicyFactory, @unchecked Sendable {
  private let lock = NSLock()
  private var versions: [ServerVersion] = []
  private let policy: any DomainUnblockPolicy

  init(policy: any DomainUnblockPolicy = StubDomainUnblockPolicy()) {
    self.policy = policy
  }

  var requestedVersions: [ServerVersion] {
    lock.withLock { versions }
  }

  func makePolicy(for version: ServerVersion) -> any DomainUnblockPolicy {
    lock.withLock { versions.append(version) }
    return policy
  }
}

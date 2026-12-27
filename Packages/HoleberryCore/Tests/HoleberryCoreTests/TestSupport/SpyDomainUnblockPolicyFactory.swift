import Foundation

@testable import HoleberryCore

/// Records every kind a `ServerLifecycleCoordinator` asks the factory for,
/// and returns the same configurable policy each time.
final class SpyDomainUnblockPolicyFactory: DomainUnblockPolicyFactory, @unchecked Sendable {
  private let lock = NSLock()
  private var kinds: [ServerKind] = []
  private let policy: any DomainUnblockPolicy

  init(policy: any DomainUnblockPolicy = StubDomainUnblockPolicy()) {
    self.policy = policy
  }

  var requestedKinds: [ServerKind] {
    lock.withLock { kinds }
  }

  func makePolicy(for kind: ServerKind) -> any DomainUnblockPolicy {
    lock.withLock { kinds.append(kind) }
    return policy
  }
}

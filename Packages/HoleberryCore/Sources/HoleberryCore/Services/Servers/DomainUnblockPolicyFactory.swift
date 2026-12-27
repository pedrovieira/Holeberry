import Foundation

/// Picks the unblock rules for a server. Chosen once, when the server's coordinator is built.
protocol DomainUnblockPolicyFactory: Sendable {
  func makePolicy(for kind: ServerKind) -> any DomainUnblockPolicy
}

struct ConcreteDomainUnblockPolicyFactory: DomainUnblockPolicyFactory {
  func makePolicy(for kind: ServerKind) -> any DomainUnblockPolicy {
    switch kind {
    case .pihole(.v5): PiholeV5DomainUnblockPolicy()
    case .pihole(.v6): PiholeV6DomainUnblockPolicy()
    }
  }
}

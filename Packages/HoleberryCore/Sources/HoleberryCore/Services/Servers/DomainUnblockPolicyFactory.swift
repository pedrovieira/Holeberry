import Foundation

/// Picks the unblock rules for a server. Chosen once, when the server's coordinator is built.
protocol DomainUnblockPolicyFactory: Sendable {
  func makePolicy(for version: PiholeVersion) -> any DomainUnblockPolicy
}

struct ConcreteDomainUnblockPolicyFactory: DomainUnblockPolicyFactory {
  func makePolicy(for version: PiholeVersion) -> any DomainUnblockPolicy {
    switch version {
    case .v5: PiholeV5DomainUnblockPolicy()
    case .v6: PiholeV6DomainUnblockPolicy()
    }
  }
}

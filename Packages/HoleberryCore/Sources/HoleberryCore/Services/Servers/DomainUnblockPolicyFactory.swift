import Foundation

/// Picks the unblock rules for a server. Chosen once, when the server's coordinator is built.
protocol DomainUnblockPolicyFactory: Sendable {
  func makePolicy(for version: ServerVersion) -> any DomainUnblockPolicy
}

struct ConcreteDomainUnblockPolicyFactory: DomainUnblockPolicyFactory {
  func makePolicy(for version: ServerVersion) -> any DomainUnblockPolicy {
    switch version {
    case .v5: PiholeV5DomainUnblockPolicy()
    case .v6: PiholeV6DomainUnblockPolicy()
    }
  }
}

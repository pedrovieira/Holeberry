import Foundation

extension ServerLifecycleCoordinator {
  /// Builds the unblock coordinator for a fresh connection, picking the
  /// server's policy from its kind. Internal so the coordinator and the
  /// connection helpers can call it.
  func makeUnblockCoordinator(
    serverID: UUID,
    kind: ServerKind,
    connection: ServerConnection
  ) -> DomainUnblockCoordinator {
    DomainUnblockCoordinator(
      serverID: serverID,
      connection: connection,
      reachability: reachability,
      store: tempUnblockStore,
      policy: unblockPolicyFactory.makePolicy(for: kind),
      notificationCenter: unblockNotificationCenter,
      retrySleep: unblockRetrySleep,
      sleep: unblockSleep
    )
  }
}

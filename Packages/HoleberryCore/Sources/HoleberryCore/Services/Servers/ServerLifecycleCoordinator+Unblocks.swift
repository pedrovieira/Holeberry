import Foundation

extension ServerLifecycleCoordinator {
  /// Builds the unblock coordinator for a fresh connection, picking the
  /// server's policy from its version. Internal so the coordinator and the
  /// connection helpers can call it.
  func makeUnblockCoordinator(
    serverID: UUID,
    version: ServerVersion,
    connection: ServerConnection
  ) -> DomainUnblockCoordinator {
    DomainUnblockCoordinator(
      serverID: serverID,
      connection: connection,
      reachability: reachability,
      store: tempUnblockStore,
      policy: unblockPolicyFactory.makePolicy(for: version),
      notificationCenter: unblockNotificationCenter,
      retrySleep: unblockRetrySleep,
      sleep: unblockSleep
    )
  }
}

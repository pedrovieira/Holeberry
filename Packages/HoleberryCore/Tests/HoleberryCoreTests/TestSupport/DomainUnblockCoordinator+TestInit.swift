import Foundation
import HoleberryCoreTestSupport

@testable import HoleberryCore

extension DomainUnblockCoordinator {
  convenience init(
    serverID: UUID,
    connection: ServerConnection,
    store: any TempUnblockStoring,
    policy: any DomainUnblockPolicy,
    notificationCenter: NotificationCenter = .default,
    backoffIntervals: [TimeInterval] = [10, 30, 120, 600],
    retrySleep: @escaping @Sendable (Duration) async throws -> Void = {
      try await ContinuousClock().sleep(for: $0)
    },
    sleep: @escaping (TimeInterval) async throws -> Void = { try await sleepForSeconds($0) },
    spawner: any BackgroundTaskSpawning = LiveBackgroundTaskSpawner(),
    now: @escaping () -> Date = Date.init
  ) {
    self.init(
      serverID: serverID,
      connection: connection,
      reachability: MockNetworkReachabilityMonitor(),
      store: store,
      policy: policy,
      notificationCenter: notificationCenter,
      backoffIntervals: backoffIntervals,
      retrySleep: retrySleep,
      sleep: sleep,
      spawner: spawner,
      now: now
    )
  }
}

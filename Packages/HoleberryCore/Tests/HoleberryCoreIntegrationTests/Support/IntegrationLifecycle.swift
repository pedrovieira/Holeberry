import Foundation
import HoleberryCoreTestSupport

@testable import HoleberryCore

/// Runs a lifecycle scenario with isolated persistence and always closes its
/// services. The scenario removes any server and credential it adds.
@MainActor
func withIntegrationLifecycle(
  _ operation:
    @MainActor (
      ServerLifecycleCoordinator, ServerRegistry, IntegrationKeychain, UserDefaults
    ) async throws -> Void
) async throws {
  let suiteName = TestDefaultsLocation.suiteName(prefix: "com.holeberry.integration.manager")
  guard let defaults = UserDefaults(suiteName: suiteName) else {
    throw IntegrationContextError.defaultsSuiteUnavailable
  }
  defaults.removePersistentDomain(forName: suiteName)
  defer { defaults.removePersistentDomain(forName: suiteName) }

  let keychain = IntegrationKeychain()
  let registry = ServerRegistry()
  let lifecycle = ServerLifecycleCoordinator(
    registry: registry,
    connections: ConcreteConnectionStore(
      serversSuite: defaults,
      keychain: keychain
    ),
    reachability: ReachabilityMonitor(),
    clientFactory: ConcreteDNSClientFactory(
      authSessionFactory: ConcreteAuthSessionFactory()
    ),
    urlSessionFactory: ConcreteURLSessionFactory(),
    versionDetector: PiholeVersionDetector(),
    certificateProbe: ConcreteCertificateProbe(),
    trustScheduler: TaskPollScheduler(),
    tempUnblockStore: ConcreteTempUnblockStore(suite: defaults),
    unblockPolicyFactory: ConcreteDomainUnblockPolicyFactory(),
    allowsServerChanges: true
  )
  lifecycle.start()
  do {
    try await operation(lifecycle, registry, keychain, defaults)
  } catch {
    let operationError = error
    await lifecycle.closeAll()
    throw operationError
  }
  await lifecycle.closeAll()
}

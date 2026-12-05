import Foundation
import HoleberryCoreTestSupport

@testable import HoleberryCore

/// The shared objects a lifecycle test drives: the registry it reads, the
/// lifecycle that writes it, and the services that read through it.
@MainActor
struct ServerStack {
  let registry: ServerRegistry
  let lifecycle: ServerLifecycleCoordinator
  let operations: ServerOperator
  let unblocks: DomainUnblockService
  let tempUnblocks: any TempUnblockStoring
}

/// Builds a registry and a lifecycle over the supplied dependencies, optionally
/// starting the lifecycle (the default).
@MainActor
func makeServerStack(
  connections: any ConnectionStoring,
  clientFactory: any DNSClientFactory,
  versionDetector: any PiholeVersionDetecting = MockPiholeVersionDetector(),
  urlSessionFactory: any URLSessionFactory = MockURLSessionFactory(),
  certificateProbe: any CertificateProbing = MockCertificateProbe(),
  retrySleep: @escaping @Sendable (Duration) async throws -> Void = { _ in },
  tempUnblockStore: any TempUnblockStoring = MockTempUnblockStore(),
  unblockPolicyFactory: any DomainUnblockPolicyFactory = ConcreteDomainUnblockPolicyFactory(),
  allowsServerChanges: Bool = true,
  persistentChangeHandler: @escaping () -> Void = {},
  start: Bool = true
) -> ServerStack {
  let registry = ServerRegistry()
  let lifecycle = ServerLifecycleCoordinator(
    registry: registry,
    connections: connections,
    clientFactory: clientFactory,
    urlSessionFactory: urlSessionFactory,
    versionDetector: versionDetector,
    certificateProbe: certificateProbe,
    retrySleep: retrySleep,
    tempUnblockStore: tempUnblockStore,
    unblockPolicyFactory: unblockPolicyFactory,
    allowsServerChanges: allowsServerChanges,
    persistentChangeHandler: persistentChangeHandler
  )
  if start {
    lifecycle.start()
  }
  return ServerStack(
    registry: registry,
    lifecycle: lifecycle,
    operations: ServerOperator(registry: registry, connections: connections),
    unblocks: DomainUnblockService(registry: registry),
    tempUnblocks: tempUnblockStore
  )
}

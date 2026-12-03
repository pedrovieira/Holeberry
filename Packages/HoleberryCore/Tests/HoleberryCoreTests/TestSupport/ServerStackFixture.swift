import Foundation
import HoleberryCoreTestSupport

@testable import HoleberryCore

/// The shared objects a lifecycle test drives: the registry it reads, the
/// lifecycle that writes it, and the services that read through it.
@MainActor
struct ServerStack {
  let registry: ServerRegistry
  let lifecycle: ServerLifecycleCoordinator
  let operations: FleetOperations
  let unblocks: DomainUnblockService
}

/// Builds a registry and a lifecycle over the supplied dependencies, optionally
/// starting the lifecycle (the default).
@MainActor
func makeServerStack(
  connections: any ConnectionStoring,
  serviceFactory: any PiholeServiceFactory,
  versionDetector: any PiholeVersionDetecting = MockPiholeVersionDetector(),
  urlSessionFactory: any URLSessionFactory = MockURLSessionFactory(),
  allowsServerChanges: Bool = true,
  persistentChangeHandler: @escaping () -> Void = {},
  start: Bool = true
) -> ServerStack {
  let registry = ServerRegistry()
  let lifecycle = ServerLifecycleCoordinator(
    registry: registry,
    connections: connections,
    serviceFactory: serviceFactory,
    urlSessionFactory: urlSessionFactory,
    versionDetector: versionDetector,
    allowsServerChanges: allowsServerChanges,
    persistentChangeHandler: persistentChangeHandler
  )
  if start {
    lifecycle.start()
  }
  return ServerStack(
    registry: registry,
    lifecycle: lifecycle,
    operations: FleetOperations(registry: registry, connections: connections),
    unblocks: DomainUnblockService(registry: registry)
  )
}

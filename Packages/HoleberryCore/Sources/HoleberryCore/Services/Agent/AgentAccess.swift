import Foundation

/// Builds, starts and stops the agent socket for the app.
@MainActor
public final class AgentAccess {
  private let controller: AgentAccessController

  init(
    permissionsStore: any AgentPermissionsStoring,
    scheduler: any PollScheduler,
    handler: any AgentRequestHandling,
    path: String,
    makeVerifier: @escaping () -> any PeerVerifying
  ) {
    controller = AgentAccessController(
      permissionsStore: permissionsStore,
      scheduler: scheduler
    ) {
      AgentSocketListener(
        path: path,
        verifier: makeVerifier()
      ) { request in
        await handler.handle(request)
      }
    }
  }

  public convenience init(
    permissionsStore: any AgentPermissionsStoring,
    serverOperator: any ServerOperating,
    blocking: any BlockingControlling,
    unblocks: any DomainUnblocking,
    scheduler: any PollScheduler,
    home: URL,
    onGravityOutcomes: @escaping ([UUID: GravityUpdateOutcome]) -> Void
  ) {
    let handler = AgentRequestHandler(
      serverOperator: serverOperator,
      blocking: blocking,
      unblocks: unblocks,
      permissions: { permissionsStore.permissions },
      onGravityOutcomes: onGravityOutcomes
    )
    self.init(
      permissionsStore: permissionsStore,
      scheduler: scheduler,
      handler: handler,
      path: Self.socketPath(home: home),
      makeVerifier: Self.makeVerifier
    )
  }

  public func start() {
    controller.start()
  }

  public func stop() {
    controller.stop()
  }

  private static func socketPath(home: URL) -> String {
    #if DEBUG
      return AgentSocketLocation.path(home: home, isDebugBuild: true)
    #else
      return AgentSocketLocation.path(home: home, isDebugBuild: false)
    #endif
  }

  private static func makeVerifier() -> any PeerVerifying {
    #if DEBUG
      return SameUserPeerVerifier()
    #else
      return SignedPeerVerifier(expectedIdentifier: Bundle.cliIdentifier)
    #endif
  }
}

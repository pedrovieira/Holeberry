import Foundation

/// Builds, starts and stops the agent socket for the app.
@MainActor
public final class AgentAccess {
  private let controller: AgentAccessController

  public init(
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
    controller = AgentAccessController(
      permissionsStore: permissionsStore,
      scheduler: scheduler
    ) {
      #if DEBUG
        let path = AgentSocketLocation.path(home: home, isDebugBuild: true)
        let verifier: any PeerVerifying = SameUserPeerVerifier()
      #else
        let path = AgentSocketLocation.path(home: home, isDebugBuild: false)
        let verifier: any PeerVerifying = SignedPeerVerifier(
          expectedIdentifier: "me.pedrovieira.holeberry.cli"
        )
      #endif
      return AgentSocketListener(
        path: path,
        verifier: verifier
      ) { request in
        await handler.handle(request)
      }
    }
  }

  public func start() {
    controller.start()
  }

  public func stop() {
    controller.stop()
  }
}

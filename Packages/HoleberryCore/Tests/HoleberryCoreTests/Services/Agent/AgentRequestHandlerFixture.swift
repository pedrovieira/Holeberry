import Foundation
import HoleberryCoreTestSupport

@testable import HoleberryCore

func readOnlyPermissions() -> AgentPermissions {
  permissions(level: .readOnly)
}

func permissions(
  isEnabled: Bool = true,
  level: AgentAccessLevel = .readAndControl,
  allowsBlockingChanges: Bool = true,
  allowsDomainUnblocks: Bool = true,
  allowsGravityUpdates: Bool = true
) -> AgentPermissions {
  AgentPermissions(
    isEnabled: isEnabled,
    level: level,
    allowsBlockingChanges: allowsBlockingChanges,
    allowsDomainUnblocks: allowsDomainUnblocks,
    allowsGravityUpdates: allowsGravityUpdates
  )
}

@MainActor
private final class AgentPermissionState {
  var value: AgentPermissions
  private(set) var readCount = 0

  init(_ value: AgentPermissions) {
    self.value = value
  }

  func current() -> AgentPermissions {
    readCount += 1
    return value
  }
}

@MainActor
final class GravityOutcomeRecorder {
  private(set) var calls: [[UUID: GravityUpdateOutcome]] = []

  func record(_ outcomes: [UUID: GravityUpdateOutcome]) {
    calls.append(outcomes)
  }
}

@MainActor
final class AgentRequestHandlerFixture {
  let serverOperator: MockServerOperator
  let blocking: MockBlockingControlling
  let unblocks: MockDomainUnblocking
  let confirming: MockAgentConfirming
  let gravityOutcomes: GravityOutcomeRecorder
  let handler: AgentRequestHandler
  private let permissionState: AgentPermissionState

  var permissions: AgentPermissions {
    get { permissionState.value }
    set { permissionState.value = newValue }
  }

  var permissionReadCount: Int {
    permissionState.readCount
  }

  init(permissions: AgentPermissions, now: @escaping () -> Date = { Date() }) {
    let permissionState = AgentPermissionState(permissions)
    let serverOperator = MockServerOperator()
    let blocking = MockBlockingControlling()
    let unblocks = MockDomainUnblocking()
    let confirming = MockAgentConfirming()
    let gravityOutcomes = GravityOutcomeRecorder()
    self.permissionState = permissionState
    self.serverOperator = serverOperator
    self.blocking = blocking
    self.unblocks = unblocks
    self.confirming = confirming
    self.gravityOutcomes = gravityOutcomes
    self.handler = AgentRequestHandler(
      serverOperator: serverOperator,
      blocking: blocking,
      unblocks: unblocks,
      confirming: confirming,
      permissions: { permissionState.current() },
      onGravityOutcomes: { gravityOutcomes.record($0) },
      now: now
    )
  }

  @discardableResult
  func configureHomeAndOffice(
    homeVersion: PiholeVersion = .v6,
    officeVersion: PiholeVersion = .v6
  ) -> (home: ServerConfig, office: ServerConfig) {
    let home = ServerConfig(label: "Home", url: "http://home.lan", version: homeVersion)
    let office = ServerConfig(label: "Office", url: "http://office.lan", version: officeVersion)
    serverOperator.servers = [home, office]
    return (home, office)
  }
}

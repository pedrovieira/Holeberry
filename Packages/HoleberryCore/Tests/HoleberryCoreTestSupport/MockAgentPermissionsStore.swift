import Combine
import Foundation
import HoleberryCore

/// Configurable mock implementing `AgentPermissionsStoring`.
@MainActor
public final class MockAgentPermissionsStore: AgentPermissionsStoring {
  private let subject: CurrentValueSubject<AgentPermissions, Never>

  public var saveErrorStub: (any Error)?
  public private(set) var saveCallCount = 0
  public private(set) var lastSavedPermissions: AgentPermissions?

  public init(permissions: AgentPermissions = .defaultValue) {
    subject = CurrentValueSubject(permissions)
  }

  public var permissions: AgentPermissions {
    get { subject.value }
    set { subject.send(newValue) }
  }

  public var permissionsPublisher: AnyPublisher<AgentPermissions, Never> {
    subject.eraseToAnyPublisher()
  }

  public func save(_ permissions: AgentPermissions) throws {
    saveCallCount += 1
    lastSavedPermissions = permissions
    if let saveErrorStub { throw saveErrorStub }
    subject.send(permissions)
  }
}

import Combine
import Foundation
import OSLog

@MainActor
public protocol AgentPermissionsStoring: AnyObject {
  var permissions: AgentPermissions { get }
  /// Sends the current permissions on subscription.
  var permissionsPublisher: AnyPublisher<AgentPermissions, Never> { get }
  func save(_ permissions: AgentPermissions) throws
}

@MainActor
public final class KeychainAgentPermissionsStore: AgentPermissionsStoring {
  private static let account = "agentPermissions"
  private static let logger = Logger(subsystem: Logger.appSubsystem, category: "agent")
  private static let encoder = JSONEncoder()
  private static let decoder = JSONDecoder()

  private let keychain: any KeychainDataStoring
  private let subject: CurrentValueSubject<AgentPermissions, Never>

  public var permissions: AgentPermissions {
    subject.value
  }

  public var permissionsPublisher: AnyPublisher<AgentPermissions, Never> {
    subject.eraseToAnyPublisher()
  }

  public init(keychain: any KeychainDataStoring) {
    self.keychain = keychain
    subject = CurrentValueSubject(AgentPermissions.defaultValue)
    subject.send(loadPermissions())
  }

  public func save(_ permissions: AgentPermissions) throws {
    let data = try Self.encoder.encode(permissions)
    try keychain.saveData(data, forKey: Self.account)
    subject.send(permissions)
  }

  private func loadPermissions() -> AgentPermissions {
    let data: Data
    do {
      guard let stored = try keychain.readData(forKey: Self.account) else {
        return AgentPermissions.defaultValue
      }
      data = stored
    } catch {
      Self.logger.error("Agent permissions could not be read from the Keychain")
      return AgentPermissions.defaultValue
    }
    do {
      return try Self.decoder.decode(AgentPermissions.self, from: data)
    } catch {
      Self.logger.error("Agent permissions could not be decoded")
      return AgentPermissions.defaultValue
    }
  }
}

import Foundation

/// One request from the `holeberry` command to the app.
public struct AgentRequest: Equatable, Sendable {
  public let command: AgentCommand
  public let serverID: UUID?

  public init(command: AgentCommand, serverID: UUID?) {
    self.command = command
    self.serverID = serverID
  }
}

/// What a request asks the app to do.
public enum AgentCommand: Equatable, Sendable {
  case servers
  case status
  case stats
  case clients
  case resume
  case updateGravity
  case blocked(limit: Int)
  case pause(seconds: Int?)
  case unblock(domain: String, seconds: Int?)

  /// The protocol's `command` value, for logs.
  public var name: String {
    switch self {
    case .servers: return "servers"
    case .status: return "status"
    case .stats: return "stats"
    case .clients: return "clients"
    case .resume: return "resume"
    case .updateGravity: return "updateGravity"
    case .blocked: return "blocked"
    case .pause: return "pause"
    case .unblock: return "unblock"
    }
  }
}

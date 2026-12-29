import Foundation

/// Holeberry's answer to one request.
public enum AgentReply: Equatable, Sendable {
  case success(AgentResult, problems: [AgentProblem])
  case failure(AgentError)
}

/// A server that did not fully take part in a successful reply.
public struct AgentProblem: Equatable, Sendable {
  public let server: String
  public let serverID: UUID
  public let message: String
  public let isSkipped: Bool

  public init(server: String, serverID: UUID, message: String, isSkipped: Bool) {
    self.server = server
    self.serverID = serverID
    self.message = message
    self.isSkipped = isSkipped
  }
}

extension [AgentProblem] {
  var hasUnskippedProblem: Bool {
    contains { !$0.isSkipped }
  }
}

/// Why Holeberry did not complete a request.
public struct AgentError: Error, Equatable, Sendable {
  public enum Code: String, Equatable, Sendable {
    case accessOff
    case actionNotAllowed
    case declined
    case confirmationBusy
    case gravityBusy
    case unknownServer
    case noServers
    case unsupported
    case invalidDomain
    case failed
    case versionMismatch
    case badRequest
  }

  public let code: Code
  public let message: String

  public init(code: Code, message: String) {
    self.code = code
    self.message = message
  }
}

/// The data of a successful reply.
public enum AgentResult: Equatable, Sendable {
  case servers([AgentServer])
  case status(AgentStatus)
  case stats(AgentStats)
  case blocked([AgentBlockedDomain])
  case clients([AgentDevice])
  case action(message: String)
}

public struct AgentServer: Equatable, Sendable {
  public let id: UUID
  public let label: String
  public let type: String
  public let url: String
  public let canUpdateGravity: Bool
  public let canUnblockDomains: Bool

  public init(
    id: UUID,
    label: String,
    type: String,
    url: String,
    canUpdateGravity: Bool,
    canUnblockDomains: Bool
  ) {
    self.id = id
    self.label = label
    self.type = type
    self.url = url
    self.canUpdateGravity = canUpdateGravity
    self.canUnblockDomains = canUnblockDomains
  }
}

public struct AgentStatus: Equatable, Sendable {
  public enum State: String, Equatable, Sendable {
    case active
    case paused
    case pausedNoEnd
    case pausedUnknownEnd
    case partial
  }

  public let state: State
  public let remainingSeconds: Int?
  public let paused: [AgentPausedServer]

  public init(state: State, remainingSeconds: Int?, paused: [AgentPausedServer]) {
    self.state = state
    self.remainingSeconds = remainingSeconds
    self.paused = paused
  }
}

public struct AgentPausedServer: Equatable, Sendable {
  public let server: String
  public let serverID: UUID
  public let remainingSeconds: Int?
  public let hasNoEnd: Bool

  public init(server: String, serverID: UUID, remainingSeconds: Int?, hasNoEnd: Bool) {
    self.server = server
    self.serverID = serverID
    self.remainingSeconds = remainingSeconds
    self.hasNoEnd = hasNoEnd
  }
}

public struct AgentStats: Equatable, Sendable {
  public let queries: Int
  public let blocked: Int
  public let blockedPercentage: Double
  public let gravityLastUpdated: Date?

  public init(queries: Int, blocked: Int, blockedPercentage: Double, gravityLastUpdated: Date?) {
    self.queries = queries
    self.blocked = blocked
    self.blockedPercentage = blockedPercentage
    self.gravityLastUpdated = gravityLastUpdated
  }
}

public struct AgentBlockedDomain: Equatable, Sendable {
  public let domain: String
  public let lastBlocked: Date
  public let count: Int
  public let lastDevice: String

  public init(domain: String, lastBlocked: Date, count: Int, lastDevice: String) {
    self.domain = domain
    self.lastBlocked = lastBlocked
    self.count = count
    self.lastDevice = lastDevice
  }
}

public struct AgentDevice: Equatable, Sendable {
  public let name: String?
  // swiftlint:disable:next identifier_name
  public let ip: String
  public let queries: Int
  public let blocked: Int
  public let server: String?

  // swiftlint:disable:next identifier_name
  public init(name: String?, ip: String, queries: Int, blocked: Int, server: String?) {
    self.name = name
    self.ip = ip
    self.queries = queries
    self.blocked = blocked
    self.server = server
  }
}

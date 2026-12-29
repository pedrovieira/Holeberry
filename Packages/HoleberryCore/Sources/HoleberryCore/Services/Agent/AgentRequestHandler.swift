import Foundation
import OSLog

/// Answers one request from the `holeberry` command.
@MainActor
public protocol AgentRequestHandling: AnyObject {
  func handle(_ request: AgentRequest) async -> AgentReply
}

/// The app's handler for requests from the `holeberry` command.
@MainActor
public final class AgentRequestHandler: AgentRequestHandling {
  let serverOperator: any ServerOperating
  let blocking: any BlockingControlling
  let unblocks: any DomainUnblocking
  let confirming: any AgentConfirming
  let permissions: () -> AgentPermissions
  let onGravityOutcomes: ([UUID: GravityUpdateOutcome]) -> Void
  let now: () -> Date
  private let logger = Logger(subsystem: Logger.appSubsystem, category: "agent")

  public init(
    serverOperator: any ServerOperating,
    blocking: any BlockingControlling,
    unblocks: any DomainUnblocking,
    confirming: any AgentConfirming,
    permissions: @escaping () -> AgentPermissions,
    onGravityOutcomes: @escaping ([UUID: GravityUpdateOutcome]) -> Void,
    now: @escaping () -> Date = { Date() }
  ) {
    self.serverOperator = serverOperator
    self.blocking = blocking
    self.unblocks = unblocks
    self.confirming = confirming
    self.permissions = permissions
    self.onGravityOutcomes = onGravityOutcomes
    self.now = now
  }

  public func handle(_ request: AgentRequest) async -> AgentReply {
    let reply = await makeReply(for: request)
    log(request.command, reply: reply)
    return reply
  }

  private func makeReply(for request: AgentRequest) async -> AgentReply {
    if let denial = permissions().denial(for: request.command) {
      return .failure(denial)
    }
    let servers = serverOperator.servers
    switch request.command {
    case .servers:
      return serversReply(servers: servers, serverID: request.serverID)
    case .status, .stats, .blocked, .clients, .pause, .resume, .unblock, .updateGravity:
      switch checkedServers(servers, serverID: request.serverID) {
      case .failure(let error):
        return .failure(error)
      case .success(let checked):
        return await reply(for: request, servers: checked)
      }
    }
  }

  func checkedServers(
    _ servers: [ServerConfig],
    serverID: UUID?
  ) -> Result<[ServerConfig], AgentError> {
    guard !servers.isEmpty else {
      return .failure(AgentError(code: .noServers, message: AgentReplyText.noServers))
    }
    if let serverID, !servers.contains(where: { $0.id == serverID }) {
      return .failure(
        AgentError(code: .unknownServer, message: AgentReplyText.unknownServer)
      )
    }
    return .success(servers)
  }

  func failedReply(_ failureTexts: [String]) -> AgentReply {
    .failure(AgentError(code: .failed, message: failureTexts.joined(separator: " ")))
  }

  private func log(_ command: AgentCommand, reply: AgentReply) {
    let outcome: String
    switch reply {
    case .success(_, let problems):
      outcome = problems.hasUnskippedProblem ? "partial" : "ok"
    case .failure(let error):
      outcome = error.code.rawValue
    }
    logger.info("\(command.name, privacy: .public) \(outcome, privacy: .public)")
  }
}

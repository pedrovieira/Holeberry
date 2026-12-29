import Foundation

private struct CapabilitySplit {
  let supported: [ServerConfig]
  let unsupported: [ServerConfig]

  var supportedIDs: Set<UUID> {
    Set(supported.map(\.id))
  }

  var unsupportedTexts: [String] {
    unsupported.map { AgentReplyText.doesNotSupport(label: $0.agentReplyLabel) }
  }

  func skippedProblem(for server: ServerConfig) -> AgentProblem {
    AgentProblem(
      server: server.agentReplyLabel,
      serverID: server.id,
      message: AgentReplyText.doesNotSupport(label: server.agentReplyLabel),
      isSkipped: true
    )
  }
}

private func splitByCapability(
  servers: [ServerConfig],
  supports: (ServerConfig) -> Bool
) -> CapabilitySplit {
  var supported: [ServerConfig] = []
  var unsupported: [ServerConfig] = []
  for server in servers {
    if supports(server) {
      supported.append(server)
    } else {
      unsupported.append(server)
    }
  }
  return CapabilitySplit(supported: supported, unsupported: unsupported)
}

private func requestedServerID(from scope: ServerScope) -> UUID? {
  guard case .server(let id) = scope else { return nil }
  return id
}

private func unsupportedReply(_ capability: CapabilitySplit) -> AgentReply {
  .failure(
    AgentError(
      code: .unsupported,
      message: capability.unsupportedTexts.joined(separator: " ")
    )
  )
}

private enum UnblockOutcomeEffect {
  case changed
  case alreadyAllowed
  case problem(String)
}

private func outcomeEffect(
  _ result: Result<DomainUnblockOutcome, ServerError>?,
  label: String,
  domain: String
) -> UnblockOutcomeEffect {
  switch result {
  case .some(.success(let outcome)):
    switch outcome {
    case .added, .renewed, .promoted:
      return .changed
    case .alreadyPresent(enabled: true):
      return .alreadyAllowed
    case .alreadyPresent(enabled: false):
      return .problem(
        AgentReplyText.disabledAllowlistEntry(label: label, domain: domain)
      )
    case .alreadyPresent(enabled: nil):
      return .problem(
        AgentReplyText.unreadableAllowlistEntry(label: label, domain: domain)
      )
    case .inProgress:
      return .problem(
        AgentReplyText.unblockInProgress(label: label, domain: domain)
      )
    }
  case .some(.failure(let error)):
    return .problem(AgentReplyText.failure(label: label, error: error))
  case .none:
    return .problem(AgentReplyText.didNotApply(label: label))
  }
}

extension AgentRequestHandler {
  func pauseReply(servers: [ServerConfig], scope: ServerScope, seconds: Int?) async -> AgentReply {
    var currentServers = servers
    if seconds == nil {
      if let refusal = await confirmationRefusal(
        .pauseWithNoEnd,
        command: .pause(seconds: nil)
      ) {
        return refusal
      }
      switch checkedServers(serverOperator.servers, serverID: requestedServerID(from: scope)) {
      case .failure(let error):
        return .failure(error)
      case .success(let refreshed):
        currentServers = scope.select(from: refreshed)
      }
    }
    let results = await blocking.applyBlockingChange(
      enabled: false,
      duration: seconds.map(TimeInterval.init),
      scope: scope
    )
    return blockingChangeReply(
      servers: currentServers,
      results: results,
      message: AgentReplyText.blockingPaused
    )
  }

  func resumeReply(servers: [ServerConfig], scope: ServerScope) async -> AgentReply {
    let results = await blocking.applyBlockingChange(
      enabled: true,
      duration: nil,
      scope: scope
    )
    return blockingChangeReply(
      servers: servers,
      results: results,
      message: AgentReplyText.blockingResumed
    )
  }

  func unblockReply(
    servers: [ServerConfig],
    scope: ServerScope,
    domain: String,
    seconds: Int?
  ) async -> AgentReply {
    var currentServers = servers
    var capability = splitByCapability(servers: servers) {
      $0.capabilities.domainUnblock.isAvailable
    }
    guard !capability.supported.isEmpty else {
      return unsupportedReply(capability)
    }
    let identity: String
    do {
      identity = try PiholeDomain.validatedIdentity(domain)
    } catch {
      return .failure(
        AgentError(code: .invalidDomain, message: AgentReplyText.invalidDomain)
      )
    }
    if seconds == nil {
      if let refusal = await confirmationRefusal(
        .unblockPermanently(domain: identity),
        command: .unblock(domain: identity, seconds: nil)
      ) {
        return refusal
      }
      switch checkedServers(serverOperator.servers, serverID: requestedServerID(from: scope)) {
      case .failure(let error):
        return .failure(error)
      case .success(let refreshed):
        currentServers = scope.select(from: refreshed)
      }
      capability = splitByCapability(servers: currentServers) {
        $0.capabilities.domainUnblock.isAvailable
      }
      guard !capability.supported.isEmpty else {
        return unsupportedReply(capability)
      }
    }
    let results = await unblocks.unblock(
      domain: identity,
      duration: seconds.map(TimeInterval.init),
      scope: scope
    )
    return unblockResultsReply(
      servers: currentServers,
      capability: capability,
      results: results,
      domain: identity
    )
  }

  func updateGravityReply(servers: [ServerConfig], scope: ServerScope) -> AgentReply {
    let capability = splitByCapability(servers: servers) {
      $0.capabilities.blocklistRefresh.isAvailable
    }
    guard !capability.supported.isEmpty else {
      return unsupportedReply(capability)
    }
    let problems = capability.unsupported.map { capability.skippedProblem(for: $0) }
    let updateScope: ServerScope
    if !capability.unsupported.isEmpty, capability.supported.count == 1 {
      updateScope = .server(capability.supported[0].id)
    } else {
      updateScope = scope
    }
    switch blocking.startGravityUpdateIfIdle(scope: updateScope) {
    case .started(let task):
      reportGravityOutcomes(task)
      return .success(
        .action(message: AgentReplyText.gravityUpdateStarted),
        problems: problems
      )
    case .alreadyRunning:
      return .success(
        .action(message: AgentReplyText.gravityAlreadyRunning),
        problems: problems
      )
    case .busy:
      return .failure(
        AgentError(code: .gravityBusy, message: AgentReplyText.gravityBusy)
      )
    }
  }

  private func confirmationRefusal(
    _ confirmation: AgentConfirmation,
    command: AgentCommand
  ) async -> AgentReply? {
    switch await confirming.confirm(confirmation) {
    case .declined:
      return .failure(
        AgentError(code: .declined, message: AgentReplyText.declined)
      )
    case .busy:
      return .failure(
        AgentError(code: .confirmationBusy, message: AgentReplyText.confirmationBusy)
      )
    case .allowed:
      break
    }
    if let denial = permissions().denial(for: command) {
      return .failure(denial)
    }
    return nil
  }

  private func blockingChangeReply(
    servers: [ServerConfig],
    results: [UUID: Bool],
    message: String
  ) -> AgentReply {
    var appliedCount = 0
    var problems: [AgentProblem] = []
    var failureTexts: [String] = []
    for server in servers {
      if results[server.id] == true {
        appliedCount += 1
      } else {
        let text = AgentReplyText.didNotApply(label: server.agentReplyLabel)
        failureTexts.append(text)
        problems.append(
          AgentProblem(
            server: server.agentReplyLabel,
            serverID: server.id,
            message: text,
            isSkipped: false
          )
        )
      }
    }
    guard appliedCount > 0 else {
      return failedReply(failureTexts)
    }
    return .success(.action(message: message), problems: problems)
  }

  private func unblockResultsReply(
    servers: [ServerConfig],
    capability: CapabilitySplit,
    results: [UUID: Result<DomainUnblockOutcome, ServerError>],
    domain: String
  ) -> AgentReply {
    let supportedIDs = capability.supportedIDs
    var changedCount = 0
    var successCount = 0
    var problems: [AgentProblem] = []
    var failureTexts: [String] = []
    for server in servers {
      if !supportedIDs.contains(server.id) {
        problems.append(capability.skippedProblem(for: server))
        continue
      }
      switch outcomeEffect(
        results[server.id],
        label: server.agentReplyLabel,
        domain: domain
      ) {
      case .changed:
        changedCount += 1
        successCount += 1
      case .alreadyAllowed:
        successCount += 1
      case .problem(let text):
        failureTexts.append(text)
        problems.append(
          AgentProblem(
            server: server.agentReplyLabel,
            serverID: server.id,
            message: text,
            isSkipped: false
          )
        )
      }
    }
    guard successCount > 0 else {
      return failedReply(failureTexts)
    }
    let message =
      changedCount > 0
      ? AgentReplyText.unblocked(domain)
      : AgentReplyText.alreadyAllowed(domain)
    return .success(.action(message: message), problems: problems)
  }

  private func reportGravityOutcomes(
    _ task: Task<[UUID: GravityUpdateOutcome], Never>
  ) {
    Task { @MainActor in
      let outcomes = await task.value
      self.onGravityOutcomes(outcomes)
    }
  }
}

import Foundation

extension AgentRequestHandler {
  private struct CollectedAnswers<Value> {
    let answers: [(server: ServerConfig, value: Value)]
    let problems: [AgentProblem]
    let failureTexts: [String]
  }

  func reply(for request: AgentRequest, servers: [ServerConfig]) async -> AgentReply {
    let scope: ServerScope
    if let serverID = request.serverID {
      scope = .server(serverID)
    } else {
      scope = .all
    }
    let selected = selectedServers(servers, serverID: request.serverID)
    switch request.command {
    case .status:
      return await statusReply(servers: selected, scope: scope)
    case .stats:
      return await statsReply(servers: selected, scope: scope)
    case .blocked(let limit):
      return await blockedReply(servers: selected, scope: scope, limit: limit)
    case .clients:
      return await clientsReply(servers: selected, scope: scope)
    case .pause(let seconds):
      return await pauseReply(servers: selected, scope: scope, seconds: seconds)
    case .resume:
      return await resumeReply(servers: selected, scope: scope)
    case .unblock(let domain, let seconds):
      return await unblockReply(servers: selected, scope: scope, domain: domain, seconds: seconds)
    case .updateGravity:
      return updateGravityReply(servers: selected, scope: scope)
    case .servers:
      return serversReply(servers: servers, serverID: request.serverID)
    }
  }

  func serversReply(servers: [ServerConfig], serverID: UUID?) -> AgentReply {
    let selected: [ServerConfig]
    if let serverID {
      guard let server = servers.first(where: { $0.id == serverID }) else {
        return .failure(
          AgentError(code: .unknownServer, message: AgentReplyText.unknownServer)
        )
      }
      selected = [server]
    } else {
      selected = servers
    }
    let rows = selected.map { server in
      AgentServer(
        id: server.id,
        label: server.agentReplyLabel,
        type: server.typeName,
        url: AgentReplyText.publicURLString(server.url),
        canUpdateGravity: server.capabilities.blocklistRefresh.isAvailable,
        canUnblockDomains: server.capabilities.domainUnblock.isAvailable
      )
    }
    return .success(.servers(rows), problems: [])
  }

  func statusReply(servers: [ServerConfig], scope: ServerScope) async -> AgentReply {
    let results = await serverOperator.getBlockingStatus(scope: scope)
    let collected = collectAnswers(for: servers, in: results, incomplete: false)
    guard !collected.answers.isEmpty else {
      return failedReply(collected.failureTexts)
    }
    return .success(.status(makeStatus(from: collected.answers)), problems: collected.problems)
  }

  func statsReply(servers: [ServerConfig], scope: ServerScope) async -> AgentReply {
    let results = await serverOperator.getQuerySummary(scope: scope)
    let collected = collectAnswers(for: servers, in: results, incomplete: true)
    guard !collected.answers.isEmpty else {
      return failedReply(collected.failureTexts)
    }
    var queries = 0
    var blocked = 0
    var oldest: Date?
    for answer in collected.answers {
      queries = DeviceQueryCount.saturatedSum(queries, answer.value.totalQueries)
      blocked = DeviceQueryCount.saturatedSum(blocked, answer.value.totalBlocked)
      if let updated = answer.value.gravityLastUpdated {
        oldest = oldest.map { min($0, updated) } ?? updated
      }
    }
    let percentage = queries > 0 ? 100 * Double(blocked) / Double(queries) : 0
    let stats = AgentStats(
      queries: queries,
      blocked: blocked,
      blockedPercentage: percentage,
      gravityLastUpdated: oldest
    )
    return .success(.stats(stats), problems: collected.problems)
  }

  func blockedReply(
    servers: [ServerConfig],
    scope: ServerScope,
    limit: Int
  ) async -> AgentReply {
    let current = now()
    let interval = DateInterval(start: current.addingTimeInterval(-3600), end: current)
    let results = await serverOperator.getRecentBlocked(
      forClientIp: nil, interval: interval, scope: scope
    )
    let collected = collectAnswers(for: servers, in: results, incomplete: true)
    guard !collected.answers.isEmpty else {
      return failedReply(collected.failureTexts)
    }
    let emptyServers = collected.answers.filter { $0.value.isEmpty }.map(\.server)
    let additionalProblems = await extraProblems(for: emptyServers) { server in
      await self.hiddenQueriesProblem(for: server)
    }
    let entries = collected.answers.flatMap(\.value)
    let rows = BlockedDomain.merged(entries).prefix(limit).map { row in
      AgentBlockedDomain(
        domain: row.domain,
        lastBlocked: row.timestamp,
        count: row.count,
        lastDevice: row.fromClientIp
      )
    }
    let problems = problemsInServerOrder(
      for: servers,
      collected: collected.problems,
      additional: additionalProblems
    )
    return .success(.blocked(rows), problems: problems)
  }

  private func hiddenQueriesProblem(for server: ServerConfig) async -> AgentProblem? {
    let deviceResults = await serverOperator.getDeviceQueryCounts(scope: .server(server.id))
    let devices = collectAnswers(for: [server], in: deviceResults, incomplete: true)
    if let problem = devices.problems.first {
      return problem
    }
    guard let deviceList = devices.answers.first?.value, deviceList.isEmpty else {
      return nil
    }
    return await summaryProblem(
      for: server,
      hiddenText: AgentReplyText.hiddenQueries(label: server.agentReplyLabel)
    )
  }

  func clientsReply(servers: [ServerConfig], scope: ServerScope) async -> AgentReply {
    let results = await serverOperator.getDeviceQueryCounts(scope: scope)
    let collected = collectAnswers(for: servers, in: results, incomplete: true)
    guard !collected.answers.isEmpty else {
      return failedReply(collected.failureTexts)
    }
    let deviceResults = collected.answers.map { (serverID: $0.server.id, devices: $0.value) }
    let emptyServers = collected.answers.filter { $0.value.isEmpty }.map(\.server)
    let additionalProblems = await extraProblems(for: emptyServers) { server in
      await self.summaryProblem(
        for: server,
        hiddenText: AgentReplyText.hiddenDevices(label: server.agentReplyLabel)
      )
    }
    let labels = Dictionary(uniqueKeysWithValues: servers.map { ($0.id, $0.agentReplyLabel) })
    let merged = DeviceQueryCount.merged(deviceResults)
    let rows = merged.map { row in
      AgentDevice(
        name: row.device.name,
        ip: row.device.ipAddress,
        queries: row.device.totalQueries,
        blocked: row.device.totalBlocked,
        server: row.serverID.flatMap { labels[$0] }
      )
    }
    let problems = problemsInServerOrder(
      for: servers,
      collected: collected.problems,
      additional: additionalProblems
    )
    return .success(.clients(rows), problems: problems)
  }

  private func failureInfo(
    for server: ServerConfig,
    error: ServerError?,
    incomplete: Bool
  ) -> (text: String, problem: AgentProblem) {
    let label = server.agentReplyLabel
    let text: String
    if let error {
      text = AgentReplyText.failure(label: label, error: error)
    } else {
      text = AgentReplyText.noResponse(label: label)
    }
    let message = incomplete ? text + AgentReplyText.incompleteSuffix : text
    return (
      text: text,
      problem: AgentProblem(server: label, serverID: server.id, message: message, isSkipped: false)
    )
  }

  private func collectAnswers<Value>(
    for servers: [ServerConfig],
    in results: [UUID: Result<Value, ServerError>],
    incomplete: Bool
  ) -> CollectedAnswers<Value> {
    var answers: [(server: ServerConfig, value: Value)] = []
    var problems: [AgentProblem] = []
    var failureTexts: [String] = []
    for server in servers {
      if case .success(let value) = results[server.id] {
        answers.append((server, value))
        continue
      }
      let error: ServerError?
      if case .failure(let failure) = results[server.id] {
        error = failure
      } else {
        error = nil
      }
      let failure = failureInfo(for: server, error: error, incomplete: incomplete)
      failureTexts.append(failure.text)
      problems.append(failure.problem)
    }
    return CollectedAnswers(answers: answers, problems: problems, failureTexts: failureTexts)
  }

  private func problemsInServerOrder(
    for servers: [ServerConfig],
    collected: [AgentProblem],
    additional: [UUID: AgentProblem]
  ) -> [AgentProblem] {
    var byServer = Dictionary(uniqueKeysWithValues: collected.map { ($0.serverID, $0) })
    for (serverID, problem) in additional {
      byServer[serverID] = problem
    }
    return servers.compactMap { byServer[$0.id] }
  }

  private func pausedEntry(server: ServerConfig, timer: DisableTimer) -> AgentPausedServer {
    switch timer {
    case .remaining(let seconds):
      let remaining = Int(exactly: seconds.rounded(.up)).map { max(0, $0) }
      return AgentPausedServer(
        server: server.agentReplyLabel,
        serverID: server.id,
        remainingSeconds: remaining,
        hasNoEnd: false
      )
    case .indefinite:
      return AgentPausedServer(
        server: server.agentReplyLabel,
        serverID: server.id,
        remainingSeconds: nil,
        hasNoEnd: true
      )
    case .unknown:
      return AgentPausedServer(
        server: server.agentReplyLabel,
        serverID: server.id,
        remainingSeconds: nil,
        hasNoEnd: false
      )
    }
  }

  private func makeStatus(
    from answered: [(server: ServerConfig, value: BlockingStatus)]
  ) -> AgentStatus {
    var paused: [AgentPausedServer] = []
    var activeCount = 0
    for item in answered {
      switch item.value {
      case .enabled:
        activeCount += 1
      case .disabled(let timer):
        paused.append(pausedEntry(server: item.server, timer: timer))
      }
    }
    if paused.isEmpty {
      return AgentStatus(state: .active, remainingSeconds: nil, paused: paused)
    }
    if activeCount > 0 {
      return AgentStatus(state: .partial, remainingSeconds: nil, paused: paused)
    }
    if paused.contains(where: \.hasNoEnd) {
      return AgentStatus(state: .pausedNoEnd, remainingSeconds: nil, paused: paused)
    }
    if paused.contains(where: { !$0.hasNoEnd && $0.remainingSeconds == nil }) {
      return AgentStatus(state: .pausedUnknownEnd, remainingSeconds: nil, paused: paused)
    }
    let longest = paused.compactMap(\.remainingSeconds).max()
    return AgentStatus(state: .paused, remainingSeconds: longest, paused: paused)
  }

  private func extraProblems(
    for servers: [ServerConfig],
    check: @escaping @MainActor @Sendable (ServerConfig) async -> AgentProblem?
  ) async -> [UUID: AgentProblem] {
    await withTaskGroup(of: (UUID, AgentProblem?).self) { group in
      for server in servers {
        group.addTask {
          (server.id, await check(server))
        }
      }
      var problems: [UUID: AgentProblem] = [:]
      for await (serverID, problem) in group {
        if let problem {
          problems[serverID] = problem
        }
      }
      return problems
    }
  }

  private func summaryProblem(
    for server: ServerConfig,
    hiddenText: String
  ) async -> AgentProblem? {
    let results = await serverOperator.getQuerySummary(scope: .server(server.id))
    let collected = collectAnswers(for: [server], in: results, incomplete: true)
    if let problem = collected.problems.first {
      return problem
    }
    guard let summary = collected.answers.first?.value else { return nil }
    guard summary.totalQueries > 0 || summary.totalBlocked > 0 else { return nil }
    return AgentProblem(
      server: server.agentReplyLabel,
      serverID: server.id,
      message: hiddenText,
      isSkipped: false
    )
  }

  private func selectedServers(_ servers: [ServerConfig], serverID: UUID?) -> [ServerConfig] {
    guard let serverID else { return servers }
    return servers.filter { $0.id == serverID }
  }
}

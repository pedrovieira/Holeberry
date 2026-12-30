import Foundation

/// Encodes and decodes the JSON messages of the agent protocol.
public enum AgentMessageCoding {
  public static let maximumRequestBytes = 65_536
  private static let decoder = JSONDecoder()
  private static let encoder: JSONEncoder = {
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.withoutEscapingSlashes]
    return encoder
  }()

  private static let simpleCommands: [String: AgentCommand] = [
    "servers": .servers,
    "status": .status,
    "stats": .stats,
    "clients": .clients,
    "resume": .resume,
    "updateGravity": .updateGravity
  ]

  public static func decodeRequest(from line: Data) throws(AgentError) -> AgentRequest {
    guard line.count <= maximumRequestBytes, line.last == 0x0A else {
      throw invalidRequest()
    }
    let body = Data(line.dropLast())
    let version: Int
    do {
      version = try Self.decoder.decode(RequestVersion.self, from: body).version
    } catch {
      throw invalidRequest()
    }
    guard version == 1 else {
      throw versionMismatch()
    }

    let wire: RequestWire
    do {
      wire = try Self.decoder.decode(RequestWire.self, from: body)
    } catch {
      throw invalidRequest()
    }
    return AgentRequest(command: try command(from: wire), serverID: try serverID(from: wire))
  }

  public static func encode(_ reply: AgentReply, timeZone: TimeZone = .current) throws -> Data {
    let data = try Self.encoder.encode(ReplyPayload(reply: reply, timeZone: timeZone))
    var output = escapingControls(in: data)
    output.append(0x0A)
    return output
  }

  private static func command(from wire: RequestWire) throws(AgentError) -> AgentCommand {
    if let simple = simpleCommands[wire.command] {
      return simple
    }
    switch wire.command {
    case "blocked":
      guard let limit = wire.limit, (1...100).contains(limit) else {
        throw invalidRequest()
      }
      return .blocked(limit: limit)
    case "pause":
      return .pause(seconds: try durationSeconds(from: wire))
    case "unblock":
      guard let domain = wire.domain else {
        throw invalidRequest()
      }
      return .unblock(domain: domain, seconds: try durationSeconds(from: wire))
    default:
      throw invalidRequest()
    }
  }

  private static func serverID(from wire: RequestWire) throws(AgentError) -> UUID? {
    guard let raw = wire.serverID else {
      return nil
    }
    guard let parsed = UUID(uuidString: raw) else {
      throw invalidRequest()
    }
    return parsed
  }

  private static func durationSeconds(from wire: RequestWire) throws(AgentError) -> Int? {
    if let seconds = wire.seconds {
      guard wire.noEnd == nil, (1...86_400).contains(seconds) else {
        throw invalidRequest()
      }
      return seconds
    }
    guard wire.noEnd == true else {
      throw invalidRequest()
    }
    return nil
  }

  private static func invalidRequest() -> AgentError {
    AgentError(code: .badRequest, message: "The request is not valid.")
  }

  private static func versionMismatch() -> AgentError {
    AgentError(
      code: .versionMismatch,
      message: "Holeberry and this command are different versions. Restart Holeberry."
    )
  }
}

private enum RequestKey: String, CodingKey {
  case command
  case serverID
  case limit
  case seconds
  case noEnd
  case domain
}

private struct RequestVersion: Decodable {
  let version: Int
}

private struct RequestWire: Decodable {
  let command: String
  let serverID: String?
  let limit: Int?
  let seconds: Int?
  let noEnd: Bool?
  let domain: String?

  init(from decoder: any Decoder) throws {
    let container = try decoder.container(keyedBy: RequestKey.self)
    command = try container.decode(String.self, forKey: .command)
    serverID = try decodeOptional(String.self, from: container, forKey: .serverID)
    limit = try decodeOptional(Int.self, from: container, forKey: .limit)
    seconds = try decodeOptional(Int.self, from: container, forKey: .seconds)
    noEnd = try decodeOptional(Bool.self, from: container, forKey: .noEnd)
    domain = try decodeOptional(String.self, from: container, forKey: .domain)
  }
}

private func decodeOptional<T: Decodable>(
  _ type: T.Type,
  from container: KeyedDecodingContainer<RequestKey>,
  forKey key: RequestKey
) throws -> T? {
  guard container.contains(key) else { return nil }
  return try container.decode(type, forKey: key)
}

private struct ReplyPayload: Encodable {
  let reply: AgentReply
  let timeZone: TimeZone

  private enum Key: String, CodingKey {
    case version
    case okValue = "ok"
    case complete
    case problems
    case error
    case servers
    case state
    case remainingSeconds
    case paused
    case window
    case queries
    case blocked
    case blockedPercentage
    case gravityLastUpdated
    case clients
    case message
  }

  func encode(to encoder: any Encoder) throws {
    var container = encoder.container(keyedBy: Key.self)
    try container.encode(1, forKey: .version)
    switch reply {
    case .success(let result, let problems):
      try container.encode(true, forKey: .okValue)
      try container.encode(!problems.hasUnskippedProblem, forKey: .complete)
      try container.encode(problems.map(ProblemPayload.init), forKey: .problems)
      try encode(result, into: &container)
    case .failure(let error):
      try container.encode(false, forKey: .okValue)
      try container.encode(
        ErrorPayload(code: error.code.rawValue, message: error.message),
        forKey: .error
      )
    }
  }

  private func encode(_ result: AgentResult, into container: inout KeyedEncodingContainer<Key>) throws {
    switch result {
    case .servers(let servers):
      try container.encode(servers.map(ServerPayload.init), forKey: .servers)
    case .status(let status):
      try container.encode(status.state.rawValue, forKey: .state)
      try container.encodeIfPresent(status.remainingSeconds, forKey: .remainingSeconds)
      try container.encode(status.paused.map(PausedServerPayload.init), forKey: .paused)
    case .stats(let stats):
      try container.encode("24h", forKey: .window)
      try container.encode(stats.queries, forKey: .queries)
      try container.encode(stats.blocked, forKey: .blocked)
      try container.encode(stats.blockedPercentage, forKey: .blockedPercentage)
      if let updated = stats.gravityLastUpdated {
        try container.encode(formatDate(updated, timeZone: timeZone), forKey: .gravityLastUpdated)
      }
    case .blocked(let domains):
      try container.encode("1h", forKey: .window)
      try container.encode(
        domains.map { BlockedDomainPayload($0, timeZone: timeZone) },
        forKey: .blocked
      )
    case .clients(let devices):
      try container.encode("24h", forKey: .window)
      try container.encode(devices.map(ClientPayload.init), forKey: .clients)
    case .action(let message):
      try container.encode(message, forKey: .message)
    }
  }
}

private struct ProblemPayload: Encodable {
  let server: String
  let serverID: String
  let message: String
  let skipped: Bool

  init(_ problem: AgentProblem) {
    server = problem.server
    serverID = problem.serverID.uuidString
    message = problem.message
    skipped = problem.isSkipped
  }
}

private struct ErrorPayload: Encodable {
  let code: String
  let message: String
}

private struct ServerPayload: Encodable {
  let id: String
  let label: String
  let type: String
  let url: String
  let canUpdateGravity: Bool
  let canUnblockDomains: Bool

  init(_ server: AgentServer) {
    id = server.id.uuidString
    label = server.label
    type = server.type
    url = server.url
    canUpdateGravity = server.canUpdateGravity
    canUnblockDomains = server.canUnblockDomains
  }
}

private struct PausedServerPayload: Encodable {
  let server: String
  let serverID: String
  let remainingSeconds: Int?
  let noEnd: Bool

  init(_ paused: AgentPausedServer) {
    server = paused.server
    serverID = paused.serverID.uuidString
    remainingSeconds = paused.remainingSeconds
    noEnd = paused.hasNoEnd
  }
}

private struct BlockedDomainPayload: Encodable {
  let domain: String
  let lastBlocked: String
  let count: Int
  let lastDevice: String

  init(_ blocked: AgentBlockedDomain, timeZone: TimeZone) {
    domain = blocked.domain
    lastBlocked = formatDate(blocked.lastBlocked, timeZone: timeZone)
    count = blocked.count
    lastDevice = blocked.lastDevice
  }
}

private struct ClientPayload: Encodable {
  let name: String?
  let ipAddress: String
  let queries: Int
  let blocked: Int
  let server: String?

  private enum CodingKeys: String, CodingKey {
    case name
    case ipAddress = "ip"
    case queries
    case blocked
    case server
  }

  init(_ device: AgentDevice) {
    name = device.name
    ipAddress = device.ip
    queries = device.queries
    blocked = device.blocked
    server = device.server
  }
}

private func formatDate(_ date: Date, timeZone: TimeZone) -> String {
  date.formatted(
    Date.ISO8601FormatStyle(
      timeZoneSeparator: .colon,
      includingFractionalSeconds: false,
      timeZone: timeZone
    )
  )
}

private func escapingControls(in data: Data) -> Data {
  let bytes = [UInt8](data)
  var output = Data()
  output.reserveCapacity(bytes.count)
  var index = 0
  while index < bytes.count {
    let byte = bytes[index]
    if byte == 0x7F {
      output.append(contentsOf: "\\u007F".utf8)
      index += 1
    } else if byte == 0xC2, index + 1 < bytes.count, (0x80...0x9F).contains(bytes[index + 1]) {
      let escape = String(format: "\\u00%02X", Int(bytes[index + 1]))
      output.append(contentsOf: escape.utf8)
      index += 2
    } else {
      output.append(byte)
      index += 1
    }
  }
  return output
}

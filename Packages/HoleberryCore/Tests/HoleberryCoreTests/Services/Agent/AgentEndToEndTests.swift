import CoreFoundation
import Foundation
import HoleberryCoreTestSupport
import Testing

@testable import HoleberryCore

private enum EndToEndTestError: Error {
  case replyNotObject
}

private struct EndToEndRequest {
  let line: String
  let command: String
  let expectsDeclined: Bool
}

private let endToEndRequests: [EndToEndRequest] = [
  EndToEndRequest(
    line: #"{"version":1,"command":"servers"}"#,
    command: "servers",
    expectsDeclined: false
  ),
  EndToEndRequest(
    line: #"{"version":1,"command":"status","serverID":"9b2D7C11-0000-4000-8000-00000000000A"}"#,
    command: "status",
    expectsDeclined: false
  ),
  EndToEndRequest(
    line: #"{"version":1,"command":"stats"}"#,
    command: "stats",
    expectsDeclined: false
  ),
  EndToEndRequest(
    line: #"{"version":1,"command":"blocked","limit":20}"#,
    command: "blocked",
    expectsDeclined: false
  ),
  EndToEndRequest(
    line: #"{"version":1,"command":"clients"}"#,
    command: "clients",
    expectsDeclined: false
  ),
  EndToEndRequest(
    line: #"{"version":1,"command":"pause","seconds":1200}"#,
    command: "pause",
    expectsDeclined: false
  ),
  EndToEndRequest(
    line: #"{"version":1,"command":"pause","noEnd":true,"serverID":"9B2D7C11-0000-4000-8000-000000000001"}"#,
    command: "pause",
    expectsDeclined: true
  ),
  EndToEndRequest(
    line: #"{"version":1,"command":"resume"}"#,
    command: "resume",
    expectsDeclined: false
  ),
  EndToEndRequest(
    line: #"{"version":1,"command":"unblock","domain":"example.com","seconds":600}"#,
    command: "unblock",
    expectsDeclined: false
  ),
  EndToEndRequest(
    line: #"{"version":1,"command":"unblock","domain":"example.com","noEnd":true}"#,
    command: "unblock",
    expectsDeclined: true
  ),
  EndToEndRequest(
    line: #"{"version":1,"command":"updateGravity"}"#,
    command: "updateGravity",
    expectsDeclined: false
  )
]

private func jsonBool(_ value: Any?) -> Bool? {
  guard let number = value as? NSNumber, CFGetTypeID(number) == CFBooleanGetTypeID() else {
    return nil
  }
  return number.boolValue
}

private func jsonInt(_ value: Any?) -> Int? {
  guard let number = value as? NSNumber, CFGetTypeID(number) != CFBooleanGetTypeID() else {
    return nil
  }
  let double = number.doubleValue
  guard double.isFinite, double.rounded() == double else { return nil }
  return number.intValue
}

private func jsonNumber(_ value: Any?) -> Double? {
  guard let number = value as? NSNumber, CFGetTypeID(number) != CFBooleanGetTypeID() else {
    return nil
  }
  return number.doubleValue
}

private func jsonDictionaryArray(_ value: Any?) -> [[String: Any]]? {
  guard let array = value as? [Any] else { return nil }
  var result: [[String: Any]] = []
  for item in array {
    guard let dictionary = item as? [String: Any] else { return nil }
    result.append(dictionary)
  }
  return result
}

private func expectSuccessEnvelope(_ reply: [String: Any]) {
  #expect(jsonInt(reply["version"]) == 1)
  #expect(jsonBool(reply["ok"]) == true)
  #expect(jsonBool(reply["complete"]) != nil)
  let problems = jsonDictionaryArray(reply["problems"])
  #expect(problems != nil)
  for problem in problems ?? [] {
    #expect(problem["server"] is String)
    #expect(problem["serverID"] is String)
    #expect(problem["message"] is String)
    #expect(jsonBool(problem["skipped"]) != nil)
  }
}

private func expectDeclinedEnvelope(_ reply: [String: Any]) {
  #expect(jsonInt(reply["version"]) == 1)
  #expect(jsonBool(reply["ok"]) == false)
  let error = reply["error"] as? [String: Any]
  #expect(error != nil)
  #expect(error?["code"] is String)
  #expect((error?["code"] as? String) == "declined")
  #expect(error?["message"] is String)
}

private func expectServersFields(_ reply: [String: Any]) {
  let servers = jsonDictionaryArray(reply["servers"])
  #expect(servers != nil)
  #expect(servers?.isEmpty == false)
  for server in servers ?? [] {
    #expect(server["id"] is String)
    #expect(server["label"] is String)
    #expect(server["type"] is String)
    #expect(server["url"] is String)
    #expect(jsonBool(server["canUpdateGravity"]) != nil)
    #expect(jsonBool(server["canUnblockDomains"]) != nil)
  }
}

private func expectStatusFields(_ reply: [String: Any]) {
  #expect(reply["state"] is String)
  #expect(jsonInt(reply["remainingSeconds"]).map { $0 >= 0 } == true)
  let paused = jsonDictionaryArray(reply["paused"])
  #expect(paused != nil)
  #expect(paused?.isEmpty == false)
  for entry in paused ?? [] {
    #expect(entry["server"] is String)
    #expect(entry["serverID"] is String)
    #expect(jsonInt(entry["remainingSeconds"]).map { $0 >= 0 } == true)
    #expect(jsonBool(entry["noEnd"]) != nil)
  }
}

private func expectStatsFields(_ reply: [String: Any]) {
  #expect(reply["window"] is String)
  #expect(jsonInt(reply["queries"]).map { $0 >= 0 } == true)
  #expect(jsonInt(reply["blocked"]).map { $0 >= 0 } == true)
  #expect(jsonNumber(reply["blockedPercentage"]) != nil)
  #expect(reply["gravityLastUpdated"] is String)
}

private func expectBlockedFields(_ reply: [String: Any]) {
  #expect(reply["window"] is String)
  let blocked = jsonDictionaryArray(reply["blocked"])
  #expect(blocked != nil)
  #expect(blocked?.isEmpty == false)
  for entry in blocked ?? [] {
    #expect(entry["domain"] is String)
    #expect(entry["lastBlocked"] is String)
    #expect(jsonInt(entry["count"]).map { $0 >= 0 } == true)
    #expect(entry["lastDevice"] is String)
  }
}

private func expectClientsFields(_ reply: [String: Any]) {
  #expect(reply["window"] is String)
  let clients = jsonDictionaryArray(reply["clients"])
  #expect(clients != nil)
  #expect(clients?.isEmpty == false)
  for client in clients ?? [] {
    #expect(client["name"] is String)
    #expect(client["ip"] is String)
    #expect(jsonInt(client["queries"]).map { $0 >= 0 } == true)
    #expect(jsonInt(client["blocked"]).map { $0 >= 0 } == true)
    #expect(client["server"] is String)
  }
}

private func expectActionFields(_ reply: [String: Any]) {
  #expect(reply["message"] is String)
}

private func sendRequest(_ line: String, path: String) async throws -> [String: Any] {
  let client = try await TestSocketClient.connect(to: path)
  defer { client.close() }
  try await client.write(Data((line + "\n").utf8))
  let replyLine = try await client.readLine()
  let object = try JSONSerialization.jsonObject(with: replyLine)
  guard let reply = object as? [String: Any] else {
    throw EndToEndTestError.replyNotObject
  }
  return reply
}

@MainActor
@Suite("Agent end to end")
struct AgentEndToEndTests {
  @Test("Every protocol request gets a reply with the contracted fields and types")
  func protocolRequests() async throws {
    let fixture = AgentRequestHandlerFixture(permissions: permissions())
    let homeID = UUID(uuidString: "9B2D7C11-0000-4000-8000-000000000001")!
    let officeID = UUID(uuidString: "9B2D7C11-0000-4000-8000-00000000000A")!
    fixture.serverOperator.servers = [
      ServerConfig(id: homeID, label: "Home", url: "http://home.lan", version: .v6),
      ServerConfig(id: officeID, label: "Office", url: "http://office.lan", version: .v6)
    ]
    fixture.serverOperator.getBlockingStatusStub = [
      homeID: .success(.enabled),
      officeID: .success(.disabled(.remaining(720)))
    ]
    fixture.serverOperator.getQuerySummaryStub = [
      homeID: .success(
        QuerySummary(
          totalQueries: 100,
          totalBlocked: 10,
          gravityLastUpdated: Date(timeIntervalSince1970: 1_700_000_000)
        )
      ),
      officeID: .failure(.network("down"))
    ]
    fixture.serverOperator.getRecentBlockedStub = [
      homeID: .success([
        BlockedDomain(
          domain: "ads.example",
          timestamp: Date(timeIntervalSince1970: 1_700_000_000),
          fromClientIp: "tv.lan"
        )
      ]),
      officeID: .success([])
    ]
    fixture.serverOperator.getDeviceQueryCountsStub = [
      homeID: .success([
        DeviceQueryCount(name: "Phone", ipAddress: "10.0.0.5", totalQueries: 10, totalBlocked: 2)
      ]),
      officeID: .success([
        DeviceQueryCount(name: "Tablet", ipAddress: "10.0.0.5", totalQueries: 5, totalBlocked: 1)
      ])
    ]
    fixture.blocking.applyBlockingChangeStub = [homeID: true, officeID: true]
    let gravityOutcomes: [UUID: GravityUpdateOutcome] = [homeID: .succeeded, officeID: .succeeded]
    fixture.blocking.startGravityUpdateIfIdleStub = .started(Task { gravityOutcomes })
    fixture.unblocks.unblockStub = [
      homeID: .success(.added),
      officeID: .success(.added)
    ]
    let handler = AgentRequestHandler(
      serverOperator: fixture.serverOperator,
      blocking: fixture.blocking,
      unblocks: fixture.unblocks,
      confirming: DecliningAgentConfirmation(),
      permissions: { fixture.permissions },
      onGravityOutcomes: { _ in }
    )
    let path = makeSocketPath()
    let listener = AgentSocketListener(
      path: path,
      verifier: MockPeerVerifying(),
      readTimeout: 60,
      keepOpenTimeout: 60,
      handler: { request in await handler.handle(request) }
    )
    defer {
      listener.stop()
      removeSocketFolder(path)
    }
    try listener.start()

    for request in endToEndRequests {
      let beforeBlocking = fixture.blocking.applyBlockingChangeCallCount
      let beforeUnblock = fixture.unblocks.unblockCallCount
      let reply = try await sendRequest(request.line, path: path)

      if request.expectsDeclined {
        expectDeclinedEnvelope(reply)
        #expect(fixture.blocking.applyBlockingChangeCallCount == beforeBlocking)
        #expect(fixture.unblocks.unblockCallCount == beforeUnblock)
        continue
      }

      expectSuccessEnvelope(reply)
      switch request.command {
      case "servers":
        expectServersFields(reply)
      case "status":
        expectStatusFields(reply)
      case "stats":
        expectStatsFields(reply)
      case "blocked":
        expectBlockedFields(reply)
      case "clients":
        expectClientsFields(reply)
      case "pause", "resume", "unblock", "updateGravity":
        expectActionFields(reply)
      default:
        Issue.record("Unexpected command \(request.command)")
      }
    }
  }
}

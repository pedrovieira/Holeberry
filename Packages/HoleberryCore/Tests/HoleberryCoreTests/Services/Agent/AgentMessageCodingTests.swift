import Foundation
import Testing

@testable import HoleberryCore

private func decode(_ json: String) throws -> AgentRequest {
  try AgentMessageCoding.decodeRequest(from: Data((json + "\n").utf8))
}

private func decodeFailure(_ json: String) -> AgentError? {
  do {
    _ = try AgentMessageCoding.decodeRequest(from: Data((json + "\n").utf8))
    return nil
  } catch {
    return error
  }
}

private func jsonDictionary(_ data: Data) throws -> [String: Any] {
  let object = try JSONSerialization.jsonObject(with: data)
  return try #require(object as? [String: Any])
}

private func sameJSONObject(_ actualData: Data, _ expectedJSON: String) throws -> Bool {
  let actual = try #require(JSONSerialization.jsonObject(with: actualData) as? NSDictionary)
  let expected = try #require(JSONSerialization.jsonObject(with: Data(expectedJSON.utf8)) as? NSDictionary)
  return actual.isEqual(expected)
}

private func date(_ iso8601UTC: String) -> Date {
  let formatter = ISO8601DateFormatter()
  formatter.formatOptions = [.withInternetDateTime]
  return formatter.date(from: iso8601UTC) ?? .distantPast
}

private func paddedStatusRequest(totalBytes: Int) -> Data {
  var data = Data(#"{"version":1,"command":"status"}"#.utf8)
  data.append(Data(repeating: 0x20, count: totalBytes - 1 - data.count))
  data.append(0x0A)
  return data
}

@Suite("AgentMessageCoding")
struct AgentMessageCodingTests {
  private let homeID = UUID(uuidString: "9B2D7C11-0000-4000-8000-000000000001")!
  private let mixedCaseID = UUID(uuidString: "9B2D7C11-0000-4000-8000-00000000000A")!

  @Test("Each request example decodes to its request")
  func requestExamples() throws {
    let examples: [(String, AgentRequest)] = [
      (#"{"version":1,"command":"servers"}"#, AgentRequest(command: .servers, serverID: nil)),
      (
        #"{"version":1,"command":"status","serverID":"9b2D7C11-0000-4000-8000-00000000000A"}"#,
        AgentRequest(command: .status, serverID: mixedCaseID)
      ),
      (#"{"version":1,"command":"stats"}"#, AgentRequest(command: .stats, serverID: nil)),
      (
        #"{"version":1,"command":"blocked","limit":20}"#,
        AgentRequest(command: .blocked(limit: 20), serverID: nil)
      ),
      (#"{"version":1,"command":"clients"}"#, AgentRequest(command: .clients, serverID: nil)),
      (
        #"{"version":1,"command":"pause","seconds":1200}"#,
        AgentRequest(command: .pause(seconds: 1200), serverID: nil)
      ),
      (
        #"{"version":1,"command":"pause","noEnd":true,"serverID":"9B2D7C11-0000-4000-8000-000000000001"}"#,
        AgentRequest(command: .pause(seconds: nil), serverID: homeID)
      ),
      (#"{"version":1,"command":"resume"}"#, AgentRequest(command: .resume, serverID: nil)),
      (
        #"{"version":1,"command":"unblock","domain":"example.com","seconds":600}"#,
        AgentRequest(command: .unblock(domain: "example.com", seconds: 600), serverID: nil)
      ),
      (
        #"{"version":1,"command":"unblock","domain":"example.com","noEnd":true}"#,
        AgentRequest(command: .unblock(domain: "example.com", seconds: nil), serverID: nil)
      ),
      (#"{"version":1,"command":"updateGravity"}"#, AgentRequest(command: .updateGravity, serverID: nil))
    ]

    for (json, expected) in examples {
      #expect(try decode(json) == expected, "\(json)")
    }
    #expect(try decode(examples[1].0).serverID == UUID(uuidString: "9B2D7C11-0000-4000-8000-00000000000A"))
  }

  @Test("Unknown fields are ignored")
  func unknownFieldsAreIgnored() throws {
    let json = #"{"version":1,"command":"servers","extra":"value","count":7}"#
    #expect(try decode(json) == AgentRequest(command: .servers, serverID: nil))
  }

  @Test("A version other than 1 is versionMismatch before the command is read")
  func versionMismatchBeforeCommand() {
    let error = decodeFailure(#"{"version":2,"command":"new"}"#)
    #expect(error?.code == .versionMismatch)
    #expect(error?.message == "Holeberry and this command are different versions. Restart Holeberry.")
    #expect(decodeFailure(#"{"version":2}"#)?.code == .versionMismatch)
  }

  @Test("A missing or non-integer version is badRequest")
  func invalidVersion() {
    let invalid = [
      #"{"command":"servers"}"#,
      #"{"version":"1","command":"servers"}"#,
      #"{"version":true,"command":"servers"}"#,
      #"{"version":null,"command":"servers"}"#
    ]
    for json in invalid {
      #expect(decodeFailure(json)?.code == .badRequest, "\(json)")
    }
  }

  @Test("An unknown command is badRequest")
  func unknownCommand() {
    #expect(decodeFailure(#"{"version":1,"command":"new"}"#)?.code == .badRequest)
    #expect(decodeFailure(#"{"version":1}"#)?.code == .badRequest)
  }

  @Test("Text that is not JSON is badRequest")
  func notJSON() {
    #expect(decodeFailure("not json")?.code == .badRequest)
    #expect(decodeFailure("")?.code == .badRequest)
  }

  @Test("A serverID that is not a UUID is badRequest")
  func invalidServerID() {
    let json = #"{"version":1,"command":"status","serverID":"not-a-uuid"}"#
    #expect(decodeFailure(json)?.code == .badRequest)
  }

  @Test("A request line must end in a newline")
  func requestEndsInNewline() throws {
    let json = #"{"version":1,"command":"servers"}"#
    #expect(throws: AgentError.self) {
      try AgentMessageCoding.decodeRequest(from: Data(json.utf8))
    }
    #expect(try decode(json) == AgentRequest(command: .servers, serverID: nil))
  }

  @Test("blocked limit must be from 1 to 100")
  func blockedLimit() throws {
    for limit in [0, 101] {
      #expect(decodeFailure(#"{"version":1,"command":"blocked","limit":\#(limit)}"#)?.code == .badRequest)
    }
    #expect(decodeFailure(#"{"version":1,"command":"blocked"}"#)?.code == .badRequest)
    #expect(decodeFailure(#"{"version":1,"command":"blocked","limit":true}"#)?.code == .badRequest)
    #expect(
      try decode(#"{"version":1,"command":"blocked","limit":1}"#)
        == AgentRequest(command: .blocked(limit: 1), serverID: nil)
    )
    #expect(
      try decode(#"{"version":1,"command":"blocked","limit":100}"#)
        == AgentRequest(command: .blocked(limit: 100), serverID: nil)
    )
  }

  @Test("A padded request decodes at 65,536 bytes and fails at 65,537 bytes")
  func paddedRequestLimit() throws {
    let atLimit = paddedStatusRequest(totalBytes: 65_536)
    #expect(atLimit.count == 65_536)
    #expect(
      try AgentMessageCoding.decodeRequest(from: atLimit)
        == AgentRequest(command: .status, serverID: nil)
    )

    let overLimit = paddedStatusRequest(totalBytes: 65_537)
    #expect(overLimit.count == 65_537)
    do {
      _ = try AgentMessageCoding.decodeRequest(from: overLimit)
      Issue.record("Expected badRequest for a line over 65,536 bytes")
    } catch {
      #expect(error.code == .badRequest)
    }
  }

  @Test("seconds must be from 1 to 86400")
  func durationLimits() throws {
    for seconds in [0, 86401] {
      #expect(
        decodeFailure(#"{"version":1,"command":"pause","seconds":\#(seconds)}"#)?.code == .badRequest
      )
      #expect(
        decodeFailure(
          #"{"version":1,"command":"unblock","domain":"example.com","seconds":\#(seconds)}"#
        )?.code == .badRequest
      )
    }
    #expect(
      try decode(#"{"version":1,"command":"pause","seconds":1}"#)
        == AgentRequest(command: .pause(seconds: 1), serverID: nil)
    )
    #expect(
      try decode(#"{"version":1,"command":"pause","seconds":86400}"#)
        == AgentRequest(command: .pause(seconds: 86400), serverID: nil)
    )
    #expect(
      try decode(#"{"version":1,"command":"unblock","domain":"example.com","seconds":1}"#)
        == AgentRequest(command: .unblock(domain: "example.com", seconds: 1), serverID: nil)
    )
    #expect(
      try decode(#"{"version":1,"command":"unblock","domain":"example.com","seconds":86400}"#)
        == AgentRequest(command: .unblock(domain: "example.com", seconds: 86400), serverID: nil)
    )
    #expect(decodeFailure(#"{"version":1,"command":"pause","seconds":true}"#)?.code == .badRequest)
  }

  @Test("pause and unblock need exactly one of seconds or noEnd true")
  func noEndRules() throws {
    let invalid = [
      #"{"version":1,"command":"pause"}"#,
      #"{"version":1,"command":"pause","noEnd":false}"#,
      #"{"version":1,"command":"pause","seconds":60,"noEnd":true}"#,
      #"{"version":1,"command":"pause","seconds":60,"noEnd":false}"#,
      #"{"version":1,"command":"pause","noEnd":"true"}"#,
      #"{"version":1,"command":"pause","seconds":60,"noEnd":null}"#,
      #"{"version":1,"command":"unblock","domain":"example.com"}"#,
      #"{"version":1,"command":"unblock","domain":"example.com","noEnd":false}"#,
      #"{"version":1,"command":"unblock","domain":"example.com","seconds":60,"noEnd":true}"#,
      #"{"version":1,"command":"unblock","domain":"example.com","noEnd":1}"#
    ]
    for json in invalid {
      #expect(decodeFailure(json)?.code == .badRequest, "\(json)")
    }
    #expect(
      try decode(#"{"version":1,"command":"pause","noEnd":true}"#)
        == AgentRequest(command: .pause(seconds: nil), serverID: nil)
    )
    #expect(decodeFailure(#"{"version":1,"command":"unblock"}"#)?.code == .badRequest)
    #expect(decodeFailure(#"{"version":1,"command":"unblock","domain":7}"#)?.code == .badRequest)
  }

  @Test("unblock keeps the domain text unchanged")
  func unblockDomainText() throws {
    let json = #"{"version":1,"command":"unblock","domain":"\"caf\u00e9\".example\\path","noEnd":true}"#
    #expect(
      try decode(json)
        == AgentRequest(
          command: .unblock(domain: "\"café\".example\\path", seconds: nil),
          serverID: nil
        )
    )
  }

  @Test("Each command reports its protocol name")
  func commandNames() {
    let commands: [(AgentCommand, String)] = [
      (.servers, "servers"),
      (.status, "status"),
      (.stats, "stats"),
      (.blocked(limit: 20), "blocked"),
      (.clients, "clients"),
      (.pause(seconds: 60), "pause"),
      (.pause(seconds: nil), "pause"),
      (.resume, "resume"),
      (.unblock(domain: "example.com", seconds: 60), "unblock"),
      (.unblock(domain: "example.com", seconds: nil), "unblock"),
      (.updateGravity, "updateGravity")
    ]
    for (command, name) in commands {
      #expect(command.name == name)
    }
  }

  @Test("Each reply example encodes to the same JSON object")
  func replyExamples() throws {
    let plusOne = TimeZone(secondsFromGMT: 3600)!
    let examples: [(AgentReply, String)] = [
      (
        .success(
          .servers([
            AgentServer(
              id: homeID,
              label: "Home",
              type: "Pi-hole v6",
              url: "https://192.168.1.2",
              canUpdateGravity: true,
              canUnblockDomains: true
            )
          ]),
          problems: []
        ),
        #"{"version":1,"ok":true,"complete":true,"problems":[],"servers":[{"id":"9B2D7C11-0000-4000-8000-000000000001","label":"Home","type":"Pi-hole v6","url":"https://192.168.1.2","canUpdateGravity":true,"canUnblockDomains":true}]}"#
      ),
      (
        .success(
          .status(
            AgentStatus(
              state: .partial,
              remainingSeconds: nil,
              paused: [
                AgentPausedServer(
                  server: "Home",
                  serverID: homeID,
                  remainingSeconds: 720,
                  hasNoEnd: false
                )
              ]
            )
          ),
          problems: []
        ),
        #"{"version":1,"ok":true,"complete":true,"problems":[],"state":"partial","paused":[{"server":"Home","serverID":"9B2D7C11-0000-4000-8000-000000000001","remainingSeconds":720,"noEnd":false}]}"#
      ),
      (
        .success(
          .stats(
            AgentStats(
              queries: 400,
              blocked: 100,
              blockedPercentage: 25.0,
              gravityLastUpdated: date("2026-12-20T02:14:25Z")
            )
          ),
          problems: []
        ),
        #"{"version":1,"ok":true,"complete":true,"problems":[],"window":"24h","queries":400,"blocked":100,"blockedPercentage":25.0,"gravityLastUpdated":"2026-12-20T03:14:25+01:00"}"#
      ),
      (
        .success(
          .blocked([
            AgentBlockedDomain(
              domain: "ads.example.com",
              lastBlocked: date("2026-12-28T13:03:11Z"),
              count: 42,
              lastDevice: "LGwebOSTV.lan"
            )
          ]),
          problems: []
        ),
        #"{"version":1,"ok":true,"complete":true,"problems":[],"window":"1h","blocked":[{"domain":"ads.example.com","lastBlocked":"2026-12-28T14:03:11+01:00","count":42,"lastDevice":"LGwebOSTV.lan"}]}"#
      ),
      (
        .success(
          .clients([
            AgentDevice(
              name: "LGwebOSTV.lan",
              ip: "192.168.1.40",
              queries: 6240,
              blocked: 2410,
              server: nil
            )
          ]),
          problems: []
        ),
        #"{"version":1,"ok":true,"complete":true,"problems":[],"window":"24h","clients":[{"name":"LGwebOSTV.lan","ip":"192.168.1.40","queries":6240,"blocked":2410}]}"#
      ),
      (
        .success(.action(message: "Blocking is paused."), problems: []),
        #"{"version":1,"ok":true,"complete":true,"problems":[],"message":"Blocking is paused."}"#
      ),
      (
        .success(.action(message: "Blocking is resumed."), problems: []),
        #"{"version":1,"ok":true,"complete":true,"problems":[],"message":"Blocking is resumed."}"#
      ),
      (
        .success(.action(message: "Unblocked example.com."), problems: []),
        #"{"version":1,"ok":true,"complete":true,"problems":[],"message":"Unblocked example.com."}"#
      ),
      (
        .success(.action(message: "Gravity update started."), problems: []),
        #"{"version":1,"ok":true,"complete":true,"problems":[],"message":"Gravity update started."}"#
      ),
      (
        .failure(
          AgentError(
            code: .accessOff,
            message: "Agent access is off. Turn it on in Holeberry Settings > AI."
          )
        ),
        #"{"version":1,"ok":false,"error":{"code":"accessOff","message":"Agent access is off. Turn it on in Holeberry Settings > AI."}}"#
      )
    ]

    for (reply, expected) in examples {
      let data = try AgentMessageCoding.encode(reply, timeZone: plusOne)
      #expect(data.last == 0x0A)
      #expect(try sameJSONObject(data, expected), "\(expected)")
    }
  }

  @Test("complete is false only for a problem that is not skipped")
  func completeFollowsSkipped() throws {
    for isSkipped in [false, true] {
      let reply = AgentReply.success(
        .action(message: "Gravity update started."),
        problems: [
          AgentProblem(
            server: "Home",
            serverID: homeID,
            message: "Home did not respond.",
            isSkipped: isSkipped
          )
        ]
      )
      let data = try AgentMessageCoding.encode(reply)
      let object = try jsonDictionary(data)
      #expect(object["complete"] as? Bool == isSkipped)
      let problems = try #require(object["problems"] as? [[String: Any]])
      let problem = try #require(problems.first)
      #expect(problem["server"] as? String == "Home")
      #expect(problem["serverID"] as? String == homeID.uuidString)
      #expect(problem["message"] as? String == "Home did not respond.")
      #expect(problem["skipped"] as? Bool == isSkipped)
    }
  }

  @Test("A nil optional reply value leaves the key out")
  func nilOptionalsAreAbsent() throws {
    let statusReply = AgentReply.success(
      .status(
        AgentStatus(
          state: .pausedNoEnd,
          remainingSeconds: nil,
          paused: [
            AgentPausedServer(
              server: "Home",
              serverID: homeID,
              remainingSeconds: nil,
              hasNoEnd: true
            )
          ]
        )
      ),
      problems: []
    )
    let status = try jsonDictionary(try AgentMessageCoding.encode(statusReply))
    #expect(!status.keys.contains("remainingSeconds"))
    let paused = try #require(status["paused"] as? [[String: Any]])
    let pausedServer = try #require(paused.first)
    #expect(!pausedServer.keys.contains("remainingSeconds"))
    #expect(pausedServer["noEnd"] as? Bool == true)

    let statsReply = AgentReply.success(
      .stats(
        AgentStats(
          queries: 1,
          blocked: 0,
          blockedPercentage: 0,
          gravityLastUpdated: nil
        )
      ),
      problems: []
    )
    let stats = try jsonDictionary(try AgentMessageCoding.encode(statsReply))
    #expect(!stats.keys.contains("gravityLastUpdated"))

    let clientsReply = AgentReply.success(
      .clients([
        AgentDevice(
          name: nil,
          ip: "192.168.1.40",
          queries: 1,
          blocked: 0,
          server: nil
        )
      ]),
      problems: []
    )
    let clients = try jsonDictionary(try AgentMessageCoding.encode(clientsReply))
    let devices = try #require(clients["clients"] as? [[String: Any]])
    let device = try #require(devices.first)
    #expect(!device.keys.contains("name"))
    #expect(!device.keys.contains("server"))
  }

  @Test("A device name with controls keeps one line and round-trips")
  func controlsInDeviceName() throws {
    let name = "first\nsecond\u{7F}\u{80}\u{85}\u{9F}café"
    let reply = AgentReply.success(
      .clients([
        AgentDevice(name: name, ip: "192.168.1.40", queries: 1, blocked: 0, server: nil)
      ]),
      problems: []
    )
    let data = try AgentMessageCoding.encode(reply)
    #expect(data.filter { $0 == 0x0A }.count == 1)
    #expect(data.last == 0x0A)
    #expect(!data.contains(0x7F))
    let text = try #require(String(bytes: data, encoding: .utf8))
    #expect(text.contains("\\u007F"))
    #expect(text.contains("\\u0080"))
    #expect(text.contains("\\u0085"))
    #expect(text.contains("\\u009F"))
    #expect(text.contains("é"))
    let object = try jsonDictionary(data)
    let clients = try #require(object["clients"] as? [[String: Any]])
    let client = try #require(clients.first)
    #expect(client["name"] as? String == name)
  }
}

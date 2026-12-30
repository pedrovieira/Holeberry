import Foundation
import HoleberryCoreTestSupport
import Testing

@testable import HoleberryCore

@MainActor
private func assertNoServiceCalls(_ fixture: AgentRequestHandlerFixture) {
  #expect(fixture.serverOperator.getBlockingStatusCallCount == 0)
  #expect(fixture.serverOperator.checkServerCallCount == 0)
  #expect(fixture.serverOperator.setBlockingCallCount == 0)
  #expect(fixture.serverOperator.getQuerySummaryCallCount == 0)
  #expect(fixture.serverOperator.refreshBlocklistsCallCount == 0)
  #expect(fixture.serverOperator.getRecentBlockedCallCount == 0)
  #expect(fixture.serverOperator.getDeviceQueryCountsCallCount == 0)
  #expect(fixture.blocking.applyBlockingChangeCallCount == 0)
  #expect(fixture.blocking.startGravityUpdateIfIdleCallCount == 0)
  #expect(fixture.unblocks.unblockCallCount == 0)
}

@MainActor
private func configureHomeOnly(_ fixture: AgentRequestHandlerFixture) -> ServerConfig {
  let home = ServerConfig(label: "Home", url: "http://home.lan", version: .v6)
  fixture.serverOperator.servers = [home]
  return home
}

@MainActor
@Suite("AgentRequestHandler reads")
struct AgentRequestHandlerReadTests {
  @Test("Access off denies every read without calling a service")
  func accessOffDeniesEveryRead() async {
    let fixture = AgentRequestHandlerFixture(permissions: permissions(isEnabled: false))
    _ = fixture.configureHomeAndOffice()
    let requests = [
      AgentRequest(command: .servers, serverID: nil),
      AgentRequest(command: .status, serverID: nil),
      AgentRequest(command: .stats, serverID: nil),
      AgentRequest(command: .blocked(limit: 20), serverID: nil),
      AgentRequest(command: .clients, serverID: nil)
    ]
    let expected = AgentReply.failure(
      AgentError(
        code: .accessOff,
        message: "Agent access is off. Turn it on in Holeberry Settings > AI."
      )
    )

    for request in requests {
      let reply = await fixture.handler.handle(request)
      #expect(reply == expected)
    }
    assertNoServiceCalls(fixture)
  }

  @Test("servers returns label, type, sanitized URL and capabilities")
  func serversReturnsServerDetails() async {
    let fixture = AgentRequestHandlerFixture(permissions: readOnlyPermissions())
    let home = ServerConfig(
      label: "Home", url: "http://user:pw@pi.hole", version: .v6
    )
    let office = ServerConfig(
      label: "Office", url: "https://office.lan", version: .v5
    )
    fixture.serverOperator.servers = [home, office]

    let reply = await fixture.handler.handle(AgentRequest(command: .servers, serverID: nil))

    #expect(
      reply
        == .success(
          .servers([
            AgentServer(
              id: home.id,
              label: "Home",
              type: "Pi-hole v6",
              url: "http://pi.hole",
              canUpdateGravity: true,
              canUnblockDomains: true
            ),
            AgentServer(
              id: office.id,
              label: "Office",
              type: "Pi-hole v5",
              url: "https://office.lan",
              canUpdateGravity: false,
              canUnblockDomains: true
            )
          ]),
          problems: []
        )
    )
    assertNoServiceCalls(fixture)
  }

  @Test("servers reply hides URL user info in labels and URLs")
  func serversReplyHidesURLUserInfoInLabelsAndURLs() async throws {
    let fixture = AgentRequestHandlerFixture(permissions: readOnlyPermissions())
    let parsedFallback = ServerConfig(
      url: "https://agentuser:agentpass@example.com:badport/path", version: .v6
    )
    let hostless = ServerConfig(
      url: "agentuser2:agentpass2@example.com", version: .v5
    )
    let blankLabel = ServerConfig(
      label: "   ", url: "http://agent-blank.lan", version: .v6
    )
    fixture.serverOperator.servers = [parsedFallback, hostless, blankLabel]

    let reply = await fixture.handler.handle(AgentRequest(command: .servers, serverID: nil))

    #expect(
      reply
        == .success(
          .servers([
            AgentServer(
              id: parsedFallback.id,
              label: "https://example.com:badport/path",
              type: "Pi-hole v6",
              url: "https://example.com:badport/path",
              canUpdateGravity: true,
              canUnblockDomains: true
            ),
            AgentServer(
              id: hostless.id,
              label: "Pi-hole",
              type: "Pi-hole v5",
              url: "",
              canUpdateGravity: false,
              canUnblockDomains: true
            ),
            AgentServer(
              id: blankLabel.id,
              label: "agent-blank.lan",
              type: "Pi-hole v6",
              url: "http://agent-blank.lan",
              canUpdateGravity: true,
              canUnblockDomains: true
            )
          ]),
          problems: []
        )
    )
    let data = try AgentMessageCoding.encode(reply)
    let text = try #require(String(bytes: data, encoding: .utf8))
    for secret in ["agentuser", "agentpass", "agentuser2", "agentpass2"] {
      #expect(!text.contains(secret))
    }
    assertNoServiceCalls(fixture)
  }

  @Test("servers with a server ID returns only that server")
  func serversWithServerIDReturnsOne() async {
    let fixture = AgentRequestHandlerFixture(permissions: readOnlyPermissions())
    let (home, office) = fixture.configureHomeAndOffice()

    let reply = await fixture.handler.handle(AgentRequest(command: .servers, serverID: office.id))

    #expect(
      reply
        == .success(
          .servers([
            AgentServer(
              id: office.id,
              label: "Office",
              type: "Pi-hole v6",
              url: "http://office.lan",
              canUpdateGravity: true,
              canUnblockDomains: true
            )
          ]),
          problems: []
        )
    )
    #expect(home.id != office.id)
    assertNoServiceCalls(fixture)
  }

  @Test("servers with no saved server is empty and other reads are noServers")
  func noSavedServers() async {
    let fixture = AgentRequestHandlerFixture(permissions: readOnlyPermissions())

    let serversReply = await fixture.handler.handle(AgentRequest(command: .servers, serverID: nil))
    #expect(serversReply == .success(.servers([]), problems: []))

    let expected = AgentReply.failure(
      AgentError(
        code: .noServers,
        message: "Holeberry has no servers. Add one in Holeberry Settings."
      )
    )
    let requests = [
      AgentRequest(command: .status, serverID: nil),
      AgentRequest(command: .stats, serverID: nil),
      AgentRequest(command: .blocked(limit: 20), serverID: nil),
      AgentRequest(command: .clients, serverID: nil)
    ]
    for request in requests {
      let reply = await fixture.handler.handle(request)
      #expect(reply == expected)
    }
    assertNoServiceCalls(fixture)
  }

  @Test("An unknown server ID is unknownServer without calling a service")
  func unknownServerID() async {
    let fixture = AgentRequestHandlerFixture(permissions: readOnlyPermissions())
    _ = fixture.configureHomeAndOffice()
    let unknownID = UUID()
    let expected = AgentReply.failure(
      AgentError(
        code: .unknownServer,
        message: #"No server has this ID. Run "holeberry servers" to see the IDs."#
      )
    )

    for command in [AgentCommand.status, .stats, .blocked(limit: 20), .clients] {
      let reply = await fixture.handler.handle(AgentRequest(command: command, serverID: unknownID))
      #expect(reply == expected)
    }
    let serversReply = await fixture.handler.handle(
      AgentRequest(command: .servers, serverID: unknownID)
    )
    #expect(serversReply == expected)
    assertNoServiceCalls(fixture)
  }

  @Test("A known server ID scopes every read to that server")
  func knownServerIDScopesReads() async {
    let fixture = AgentRequestHandlerFixture(permissions: readOnlyPermissions())
    let (home, office) = fixture.configureHomeAndOffice()
    let homeDate = Date(timeIntervalSince1970: 100)
    let device = DeviceQueryCount(
      name: "Phone", ipAddress: "10.0.0.5", totalQueries: 10, totalBlocked: 2
    )
    fixture.serverOperator.getBlockingStatusStub = [
      home.id: .success(.enabled), office.id: .success(.disabled(.indefinite))
    ]
    fixture.serverOperator.getQuerySummaryStub = [
      home.id: .success(
        QuerySummary(totalQueries: 100, totalBlocked: 10, gravityLastUpdated: homeDate)
      ),
      office.id: .success(
        QuerySummary(totalQueries: 300, totalBlocked: 90, gravityLastUpdated: Date())
      )
    ]
    fixture.serverOperator.getRecentBlockedStub = [
      home.id: .success([]), office.id: .success([])
    ]
    fixture.serverOperator.getDeviceQueryCountsStub = [
      home.id: .success([device]), office.id: .success([])
    ]

    let statusReply = await fixture.handler.handle(
      AgentRequest(command: .status, serverID: home.id)
    )
    #expect(
      statusReply
        == .success(
          .status(AgentStatus(state: .active, remainingSeconds: nil, paused: [])),
          problems: []
        )
    )
    let statsReply = await fixture.handler.handle(
      AgentRequest(command: .stats, serverID: home.id)
    )
    #expect(
      statsReply
        == .success(
          .stats(
            AgentStats(
              queries: 100,
              blocked: 10,
              blockedPercentage: 10.0,
              gravityLastUpdated: homeDate
            )
          ),
          problems: []
        )
    )
    let blockedReply = await fixture.handler.handle(
      AgentRequest(command: .blocked(limit: 20), serverID: home.id)
    )
    #expect(blockedReply == .success(.blocked([]), problems: []))
    let clientsReply = await fixture.handler.handle(
      AgentRequest(command: .clients, serverID: home.id)
    )
    #expect(
      clientsReply
        == .success(
          .clients([
            AgentDevice(
              name: "Phone", ip: "10.0.0.5", queries: 10, blocked: 2, server: nil
            )
          ]),
          problems: []
        )
    )
    #expect(fixture.serverOperator.getBlockingStatusLastScope == .server(home.id))
    #expect(fixture.serverOperator.getQuerySummaryLastScope == .server(home.id))
    #expect(fixture.serverOperator.getRecentBlockedLastScope == .server(home.id))
    #expect(fixture.serverOperator.getDeviceQueryCountsLastScope == .server(home.id))
  }

  @Test("status is active when both servers are enabled")
  func statusActive() async {
    let fixture = AgentRequestHandlerFixture(permissions: readOnlyPermissions())
    let (home, office) = fixture.configureHomeAndOffice()
    fixture.serverOperator.getBlockingStatusStub = [
      home.id: .success(.enabled), office.id: .success(.enabled)
    ]

    let reply = await fixture.handler.handle(AgentRequest(command: .status, serverID: nil))

    #expect(
      reply
        == .success(
          .status(AgentStatus(state: .active, remainingSeconds: nil, paused: [])),
          problems: []
        )
    )
  }

  @Test("status is partial when one server is paused and the other enabled")
  func statusPartial() async {
    let fixture = AgentRequestHandlerFixture(permissions: readOnlyPermissions())
    let (home, office) = fixture.configureHomeAndOffice()
    fixture.serverOperator.getBlockingStatusStub = [
      home.id: .success(.disabled(.remaining(720))), office.id: .success(.enabled)
    ]

    let reply = await fixture.handler.handle(AgentRequest(command: .status, serverID: nil))

    #expect(
      reply
        == .success(
          .status(
            AgentStatus(
              state: .partial,
              remainingSeconds: nil,
              paused: [
                AgentPausedServer(
                  server: "Home", serverID: home.id, remainingSeconds: 720, hasNoEnd: false
                )
              ]
            )
          ),
          problems: []
        )
    )
  }

  @Test("status is paused with the longest remaining time when both are timed")
  func statusPaused() async {
    let fixture = AgentRequestHandlerFixture(permissions: readOnlyPermissions())
    let (home, office) = fixture.configureHomeAndOffice()
    fixture.serverOperator.getBlockingStatusStub = [
      home.id: .success(.disabled(.remaining(300))),
      office.id: .success(.disabled(.remaining(900)))
    ]

    let reply = await fixture.handler.handle(AgentRequest(command: .status, serverID: nil))

    #expect(
      reply
        == .success(
          .status(
            AgentStatus(
              state: .paused,
              remainingSeconds: 900,
              paused: [
                AgentPausedServer(
                  server: "Home", serverID: home.id, remainingSeconds: 300, hasNoEnd: false
                ),
                AgentPausedServer(
                  server: "Office", serverID: office.id, remainingSeconds: 900, hasNoEnd: false
                )
              ]
            )
          ),
          problems: []
        )
    )
  }

  @Test("status rounds remaining seconds up")
  func statusRoundsRemainingUp() async {
    let fixture = AgentRequestHandlerFixture(permissions: readOnlyPermissions())
    let (home, office) = fixture.configureHomeAndOffice()
    fixture.serverOperator.getBlockingStatusStub = [
      home.id: .success(.disabled(.remaining(300.2))),
      office.id: .success(.disabled(.remaining(299.1)))
    ]

    let reply = await fixture.handler.handle(AgentRequest(command: .status, serverID: nil))

    #expect(
      reply
        == .success(
          .status(
            AgentStatus(
              state: .paused,
              remainingSeconds: 301,
              paused: [
                AgentPausedServer(
                  server: "Home", serverID: home.id, remainingSeconds: 301, hasNoEnd: false
                ),
                AgentPausedServer(
                  server: "Office", serverID: office.id, remainingSeconds: 300, hasNoEnd: false
                )
              ]
            )
          ),
          problems: []
        )
    )
  }

  @Test("status is pausedNoEnd when one paused server has no end time")
  func statusPausedNoEnd() async {
    let fixture = AgentRequestHandlerFixture(permissions: readOnlyPermissions())
    let (home, office) = fixture.configureHomeAndOffice()
    fixture.serverOperator.getBlockingStatusStub = [
      home.id: .success(.disabled(.indefinite)),
      office.id: .success(.disabled(.remaining(900)))
    ]

    let reply = await fixture.handler.handle(AgentRequest(command: .status, serverID: nil))

    #expect(
      reply
        == .success(
          .status(
            AgentStatus(
              state: .pausedNoEnd,
              remainingSeconds: nil,
              paused: [
                AgentPausedServer(
                  server: "Home", serverID: home.id, remainingSeconds: nil, hasNoEnd: true
                ),
                AgentPausedServer(
                  server: "Office", serverID: office.id, remainingSeconds: 900, hasNoEnd: false
                )
              ]
            )
          ),
          problems: []
        )
    )
  }

  @Test("status is pausedUnknownEnd when one paused end time is unknown")
  func statusPausedUnknownEnd() async {
    let fixture = AgentRequestHandlerFixture(permissions: readOnlyPermissions())
    let (home, office) = fixture.configureHomeAndOffice()
    fixture.serverOperator.getBlockingStatusStub = [
      home.id: .success(.disabled(.unknown)),
      office.id: .success(.disabled(.remaining(900)))
    ]

    let reply = await fixture.handler.handle(AgentRequest(command: .status, serverID: nil))

    #expect(
      reply
        == .success(
          .status(
            AgentStatus(
              state: .pausedUnknownEnd,
              remainingSeconds: nil,
              paused: [
                AgentPausedServer(
                  server: "Home", serverID: home.id, remainingSeconds: nil, hasNoEnd: false
                ),
                AgentPausedServer(
                  server: "Office", serverID: office.id, remainingSeconds: 900, hasNoEnd: false
                )
              ]
            )
          ),
          problems: []
        )
    )
  }

  @Test("status treats a remaining time that does not fit in Int as unknown")
  func statusOverflowRemainingIsUnknown() async {
    let fixture = AgentRequestHandlerFixture(permissions: readOnlyPermissions())
    let (home, office) = fixture.configureHomeAndOffice()
    fixture.serverOperator.getBlockingStatusStub = [
      home.id: .success(.disabled(.remaining(1e30))),
      office.id: .success(.disabled(.remaining(900)))
    ]

    let reply = await fixture.handler.handle(AgentRequest(command: .status, serverID: nil))

    #expect(
      reply
        == .success(
          .status(
            AgentStatus(
              state: .pausedUnknownEnd,
              remainingSeconds: nil,
              paused: [
                AgentPausedServer(
                  server: "Home", serverID: home.id, remainingSeconds: nil, hasNoEnd: false
                ),
                AgentPausedServer(
                  server: "Office", serverID: office.id, remainingSeconds: 900, hasNoEnd: false
                )
              ]
            )
          ),
          problems: []
        )
    )
  }

  @Test("status counts only servers that answered")
  func statusCountsAnsweredServers() async {
    let fixture = AgentRequestHandlerFixture(permissions: readOnlyPermissions())
    let (home, office) = fixture.configureHomeAndOffice()
    fixture.serverOperator.getBlockingStatusStub = [
      home.id: .success(.enabled), office.id: .failure(.network("down"))
    ]

    let reply = await fixture.handler.handle(AgentRequest(command: .status, serverID: nil))

    #expect(
      reply
        == .success(
          .status(AgentStatus(state: .active, remainingSeconds: nil, paused: [])),
          problems: [
            AgentProblem(
              server: "Office",
              serverID: office.id,
              message: "Office did not respond.",
              isSkipped: false
            )
          ]
        )
    )
  }

  @Test("stats sums queries and blocked and uses the oldest Gravity date")
  func statsSumsAndUsesOldestGravityDate() async {
    let fixture = AgentRequestHandlerFixture(permissions: readOnlyPermissions())
    let (home, office) = fixture.configureHomeAndOffice()
    let older = Date(timeIntervalSince1970: 1_700_000_000)
    let newer = older.addingTimeInterval(3600)
    fixture.serverOperator.getQuerySummaryStub = [
      home.id: .success(
        QuerySummary(totalQueries: 100, totalBlocked: 10, gravityLastUpdated: newer)
      ),
      office.id: .success(
        QuerySummary(totalQueries: 300, totalBlocked: 90, gravityLastUpdated: older)
      )
    ]

    let reply = await fixture.handler.handle(AgentRequest(command: .stats, serverID: nil))

    #expect(
      reply
        == .success(
          .stats(
            AgentStats(
              queries: 400,
              blocked: 100,
              blockedPercentage: 25.0,
              gravityLastUpdated: older
            )
          ),
          problems: []
        )
    )
    #expect(fixture.serverOperator.getQuerySummaryLastScope == .all)
  }

  @Test("stats with no queries has zero blocked percentage")
  func statsZeroQueries() async {
    let fixture = AgentRequestHandlerFixture(permissions: readOnlyPermissions())
    let (home, office) = fixture.configureHomeAndOffice()
    fixture.serverOperator.getQuerySummaryStub = [
      home.id: .success(QuerySummary(totalQueries: 0, totalBlocked: 0)),
      office.id: .success(QuerySummary(totalQueries: 0, totalBlocked: 0))
    ]

    let reply = await fixture.handler.handle(AgentRequest(command: .stats, serverID: nil))

    #expect(
      reply
        == .success(
          .stats(
            AgentStats(
              queries: 0, blocked: 0, blockedPercentage: 0, gravityLastUpdated: nil
            )
          ),
          problems: []
        )
    )
  }

  @Test("stats reports a network failure with the incomplete totals suffix")
  func statsPartialFailure() async {
    let fixture = AgentRequestHandlerFixture(permissions: readOnlyPermissions())
    let (home, office) = fixture.configureHomeAndOffice()
    let gravityDate = Date(timeIntervalSince1970: 1_700_000_000)
    fixture.serverOperator.getQuerySummaryStub = [
      home.id: .success(
        QuerySummary(totalQueries: 100, totalBlocked: 10, gravityLastUpdated: gravityDate)
      ),
      office.id: .failure(.network("timed out"))
    ]

    let reply = await fixture.handler.handle(AgentRequest(command: .stats, serverID: nil))

    #expect(
      reply
        == .success(
          .stats(
            AgentStats(
              queries: 100,
              blocked: 10,
              blockedPercentage: 10.0,
              gravityLastUpdated: gravityDate
            )
          ),
          problems: [
            AgentProblem(
              server: "Office",
              serverID: office.id,
              message: "Office did not respond. Totals are incomplete.",
              isSkipped: false
            )
          ]
        )
    )
  }

  @Test("Failure texts use the fixed wording for each kind of server failure")
  func failureTexts() async {
    let failures: [(ServerError, String)] = [
      (
        .invalidCredentials,
        "Office did not accept the saved password or token. Totals are incomplete."
      ),
      (
        .tlsUntrusted,
        "Office has a certificate that Holeberry does not trust. Totals are incomplete."
      ),
      (
        .server(500, "secret-token"),
        "Office gave an answer that Holeberry cannot use. Totals are incomplete."
      ),
      (
        .rateLimited,
        "Office does not allow a new sign-in now. Try again later. Totals are incomplete."
      ),
      (
        .sessionLimitReached,
        "Office does not allow a new sign-in now. Try again later. Totals are incomplete."
      )
    ]

    for (error, message) in failures {
      let fixture = AgentRequestHandlerFixture(permissions: readOnlyPermissions())
      let (home, office) = fixture.configureHomeAndOffice()
      fixture.serverOperator.getQuerySummaryStub = [
        home.id: .success(QuerySummary(totalQueries: 10, totalBlocked: 1)),
        office.id: .failure(error)
      ]

      let reply = await fixture.handler.handle(AgentRequest(command: .stats, serverID: nil))

      #expect(
        reply
          == .success(
            .stats(
              AgentStats(
                queries: 10, blocked: 1, blockedPercentage: 10.0, gravityLastUpdated: nil
              )
            ),
            problems: [
              AgentProblem(
                server: "Office", serverID: office.id, message: message, isSkipped: false
              )
            ]
          ),
        "\(error)"
      )
    }
  }

  @Test("Every read fails when every server fails, without the incomplete suffix")
  func everyServerFails() async {
    let fixture = AgentRequestHandlerFixture(permissions: readOnlyPermissions())
    let (home, office) = fixture.configureHomeAndOffice()
    let statusFailure: Result<BlockingStatus, ServerError> = .failure(.network("down"))
    fixture.serverOperator.getBlockingStatusStub = [
      home.id: statusFailure, office.id: statusFailure
    ]
    let summaryFailure: Result<QuerySummary, ServerError> = .failure(.network("down"))
    fixture.serverOperator.getQuerySummaryStub = [
      home.id: summaryFailure, office.id: summaryFailure
    ]
    let blockedFailure: Result<[BlockedDomain], ServerError> = .failure(.network("down"))
    fixture.serverOperator.getRecentBlockedStub = [
      home.id: blockedFailure, office.id: blockedFailure
    ]
    let deviceFailure: Result<[DeviceQueryCount], ServerError> = .failure(.network("down"))
    fixture.serverOperator.getDeviceQueryCountsStub = [
      home.id: deviceFailure, office.id: deviceFailure
    ]
    let expected = AgentReply.failure(
      AgentError(code: .failed, message: "Home did not respond. Office did not respond.")
    )

    for command in [AgentCommand.status, .stats, .blocked(limit: 20), .clients] {
      let reply = await fixture.handler.handle(AgentRequest(command: command, serverID: nil))
      #expect(reply == expected)
    }
  }

  @Test("A server missing from a result dictionary becomes a problem")
  func missingServerResultBecomesProblem() async {
    let fixture = AgentRequestHandlerFixture(permissions: readOnlyPermissions())
    let (home, office) = fixture.configureHomeAndOffice()
    fixture.serverOperator.getQuerySummaryStub = [
      home.id: .success(QuerySummary(totalQueries: 100, totalBlocked: 10))
    ]

    let reply = await fixture.handler.handle(AgentRequest(command: .stats, serverID: nil))

    #expect(
      reply
        == .success(
          .stats(
            AgentStats(
              queries: 100, blocked: 10, blockedPercentage: 10.0, gravityLastUpdated: nil
            )
          ),
          problems: [
            AgentProblem(
              server: "Office",
              serverID: office.id,
              message: "Office did not respond. Totals are incomplete.",
              isSkipped: false
            )
          ]
        )
    )
  }

  @Test("stats saturates overflowing totals and encodes the reply")
  func statsSaturatesOverflow() async throws {
    let fixture = AgentRequestHandlerFixture(permissions: readOnlyPermissions())
    let (home, office) = fixture.configureHomeAndOffice()
    fixture.serverOperator.getQuerySummaryStub = [
      home.id: .success(QuerySummary(totalQueries: Int.max, totalBlocked: Int.max)),
      office.id: .success(QuerySummary(totalQueries: 100, totalBlocked: 100))
    ]

    let reply = await fixture.handler.handle(AgentRequest(command: .stats, serverID: nil))

    guard case .success(.stats(let stats), let problems) = reply else {
      Issue.record("Expected a successful stats reply")
      return
    }
    #expect(stats.queries == Int.max)
    #expect(stats.blocked == Int.max)
    #expect(problems.isEmpty)
    let data = try AgentMessageCoding.encode(reply)
    #expect(data.last == 0x0A)
  }

  @Test("blocked reports hidden queries when a server has no rows and no devices")
  func blockedHiddenQueries() async {
    let fixture = AgentRequestHandlerFixture(permissions: readOnlyPermissions())
    let home = configureHomeOnly(fixture)
    fixture.serverOperator.getRecentBlockedStub = [home.id: .success([])]
    fixture.serverOperator.getDeviceQueryCountsStub = [home.id: .success([])]
    fixture.serverOperator.getQuerySummaryStub = [
      home.id: .success(QuerySummary(totalQueries: 50, totalBlocked: 0))
    ]

    let reply = await fixture.handler.handle(
      AgentRequest(command: .blocked(limit: 20), serverID: nil)
    )

    #expect(
      reply
        == .success(
          .blocked([]),
          problems: [
            AgentProblem(
              server: "Home",
              serverID: home.id,
              message: "Home returned no queries. Pi-hole can be set to hide its queries.",
              isSkipped: false
            )
          ]
        )
    )
    #expect(fixture.serverOperator.getDeviceQueryCountsCallCount == 1)
    #expect(fixture.serverOperator.getDeviceQueryCountsLastScope == .server(home.id))
    #expect(fixture.serverOperator.getQuerySummaryCallCount == 1)
    #expect(fixture.serverOperator.getQuerySummaryLastScope == .server(home.id))
  }

  @Test("blocked treats a quiet hour with devices as complete")
  func blockedQuietHourWithDevice() async {
    let fixture = AgentRequestHandlerFixture(permissions: readOnlyPermissions())
    let home = configureHomeOnly(fixture)
    fixture.serverOperator.getRecentBlockedStub = [home.id: .success([])]
    fixture.serverOperator.getDeviceQueryCountsStub = [
      home.id: .success([
        DeviceQueryCount(
          name: "Phone", ipAddress: "10.0.0.5", totalQueries: 10, totalBlocked: 2
        )
      ])
    ]
    fixture.serverOperator.getQuerySummaryStub = [
      home.id: .success(QuerySummary(totalQueries: 50, totalBlocked: 0))
    ]

    let reply = await fixture.handler.handle(
      AgentRequest(command: .blocked(limit: 20), serverID: nil)
    )

    #expect(reply == .success(.blocked([]), problems: []))
    #expect(fixture.serverOperator.getDeviceQueryCountsCallCount == 1)
    #expect(fixture.serverOperator.getDeviceQueryCountsLastScope == .server(home.id))
    #expect(fixture.serverOperator.getQuerySummaryCallCount == 0)
  }

  @Test("blocked treats a fresh server with zero totals as complete")
  func blockedFreshServerZeroTotal() async {
    let fixture = AgentRequestHandlerFixture(permissions: readOnlyPermissions())
    let home = configureHomeOnly(fixture)
    fixture.serverOperator.getRecentBlockedStub = [home.id: .success([])]
    fixture.serverOperator.getDeviceQueryCountsStub = [home.id: .success([])]
    fixture.serverOperator.getQuerySummaryStub = [
      home.id: .success(QuerySummary(totalQueries: 0, totalBlocked: 0))
    ]

    let reply = await fixture.handler.handle(
      AgentRequest(command: .blocked(limit: 20), serverID: nil)
    )

    #expect(reply == .success(.blocked([]), problems: []))
    #expect(fixture.serverOperator.getDeviceQueryCountsCallCount == 1)
    #expect(fixture.serverOperator.getDeviceQueryCountsLastScope == .server(home.id))
    #expect(fixture.serverOperator.getQuerySummaryCallCount == 1)
    #expect(fixture.serverOperator.getQuerySummaryLastScope == .server(home.id))
  }

  @Test("blocked reports a failed device read as incomplete")
  func blockedDeviceReadFailure() async {
    let fixture = AgentRequestHandlerFixture(permissions: readOnlyPermissions())
    let home = configureHomeOnly(fixture)
    fixture.serverOperator.getRecentBlockedStub = [home.id: .success([])]
    fixture.serverOperator.getDeviceQueryCountsStub = [home.id: .failure(.network("down"))]

    let reply = await fixture.handler.handle(
      AgentRequest(command: .blocked(limit: 20), serverID: nil)
    )

    #expect(
      reply
        == .success(
          .blocked([]),
          problems: [
            AgentProblem(
              server: "Home",
              serverID: home.id,
              message: "Home did not respond. Totals are incomplete.",
              isSkipped: false
            )
          ]
        )
    )
    #expect(fixture.serverOperator.getDeviceQueryCountsCallCount == 1)
    #expect(fixture.serverOperator.getQuerySummaryCallCount == 0)
  }

  @Test("blocked reports a failed summary read as incomplete")
  func blockedSummaryReadFailure() async {
    let fixture = AgentRequestHandlerFixture(permissions: readOnlyPermissions())
    let home = configureHomeOnly(fixture)
    fixture.serverOperator.getRecentBlockedStub = [home.id: .success([])]
    fixture.serverOperator.getDeviceQueryCountsStub = [home.id: .success([])]
    fixture.serverOperator.getQuerySummaryStub = [home.id: .failure(.network("down"))]

    let reply = await fixture.handler.handle(
      AgentRequest(command: .blocked(limit: 20), serverID: nil)
    )

    #expect(
      reply
        == .success(
          .blocked([]),
          problems: [
            AgentProblem(
              server: "Home",
              serverID: home.id,
              message: "Home did not respond. Totals are incomplete.",
              isSkipped: false
            )
          ]
        )
    )
    #expect(fixture.serverOperator.getDeviceQueryCountsCallCount == 1)
    #expect(fixture.serverOperator.getQuerySummaryCallCount == 1)
    #expect(fixture.serverOperator.getQuerySummaryLastScope == .server(home.id))
  }

  @Test("blocked keeps rows from one server and reports only the hidden server")
  func blockedRowsAndHiddenOtherServer() async {
    let fixture = AgentRequestHandlerFixture(permissions: readOnlyPermissions())
    let (home, office) = fixture.configureHomeAndOffice()
    let timestamp = Date(timeIntervalSince1970: 1_700_000_000)
    let row = BlockedDomain(
      domain: "ads.example", timestamp: timestamp, fromClientIp: "tv.lan"
    )
    fixture.serverOperator.getRecentBlockedStub = [
      home.id: .success([row]),
      office.id: .success([])
    ]
    fixture.serverOperator.getDeviceQueryCountsStub = [
      home.id: .success([
        DeviceQueryCount(
          name: "Phone", ipAddress: "10.0.0.5", totalQueries: 10, totalBlocked: 2
        )
      ]),
      office.id: .success([])
    ]
    fixture.serverOperator.getQuerySummaryStub = [
      home.id: .success(QuerySummary(totalQueries: 10, totalBlocked: 2)),
      office.id: .success(QuerySummary(totalQueries: 50, totalBlocked: 0))
    ]

    let reply = await fixture.handler.handle(
      AgentRequest(command: .blocked(limit: 20), serverID: nil)
    )

    #expect(
      reply
        == .success(
          .blocked([
            AgentBlockedDomain(
              domain: "ads.example",
              lastBlocked: timestamp,
              count: 1,
              lastDevice: "tv.lan"
            )
          ]),
          problems: [
            AgentProblem(
              server: "Office",
              serverID: office.id,
              message: "Office returned no queries. Pi-hole can be set to hide its queries.",
              isSkipped: false
            )
          ]
        )
    )
    #expect(fixture.serverOperator.getDeviceQueryCountsCallCount == 1)
    #expect(fixture.serverOperator.getDeviceQueryCountsLastScope == .server(office.id))
    #expect(fixture.serverOperator.getQuerySummaryCallCount == 1)
    #expect(fixture.serverOperator.getQuerySummaryLastScope == .server(office.id))
  }

  @Test("blocked keeps hidden and failure problems in saved server order")
  func blockedProblemsInSavedOrder() async {
    let fixture = AgentRequestHandlerFixture(permissions: readOnlyPermissions())
    let (home, office) = fixture.configureHomeAndOffice()
    fixture.serverOperator.getRecentBlockedStub = [
      home.id: .success([]),
      office.id: .failure(.network("down"))
    ]
    fixture.serverOperator.getDeviceQueryCountsStub = [home.id: .success([])]
    fixture.serverOperator.getQuerySummaryStub = [
      home.id: .success(QuerySummary(totalQueries: 50, totalBlocked: 0))
    ]

    let reply = await fixture.handler.handle(
      AgentRequest(command: .blocked(limit: 20), serverID: nil)
    )

    #expect(
      reply
        == .success(
          .blocked([]),
          problems: [
            AgentProblem(
              server: "Home",
              serverID: home.id,
              message: "Home returned no queries. Pi-hole can be set to hide its queries.",
              isSkipped: false
            ),
            AgentProblem(
              server: "Office",
              serverID: office.id,
              message: "Office did not respond. Totals are incomplete.",
              isSkipped: false
            )
          ]
        )
    )
  }

  @Test("blocked merges all servers, applies the limit and reads the last hour")
  func blockedMergesAndLimits() async throws {
    let fixedNow = Date(timeIntervalSince1970: 2_000_000)
    let fixture = AgentRequestHandlerFixture(permissions: readOnlyPermissions(), now: { fixedNow })
    let (home, office) = fixture.configureHomeAndOffice()
    let oldTime = fixedNow.addingTimeInterval(-3000)
    let sharedTime = fixedNow.addingTimeInterval(-2000)
    let newestTime = fixedNow.addingTimeInterval(-1000)
    let sharedHome = BlockedDomain(
      domain: "shared.example", timestamp: sharedTime, fromClientIp: "tv.lan"
    )
    let old = BlockedDomain(
      domain: "old.example", timestamp: oldTime, fromClientIp: "old.lan"
    )
    let sharedOffice = BlockedDomain(
      domain: "shared.example", timestamp: sharedTime, fromClientIp: "tv.lan"
    )
    let newest = BlockedDomain(
      domain: "new.example", timestamp: newestTime, fromClientIp: "laptop.lan"
    )
    fixture.serverOperator.getRecentBlockedStub = [
      home.id: .success([sharedHome, old]),
      office.id: .success([sharedOffice, newest])
    ]

    let reply = await fixture.handler.handle(
      AgentRequest(command: .blocked(limit: 2), serverID: nil)
    )

    #expect(
      reply
        == .success(
          .blocked([
            AgentBlockedDomain(
              domain: "new.example",
              lastBlocked: newestTime,
              count: 1,
              lastDevice: "laptop.lan"
            ),
            AgentBlockedDomain(
              domain: "shared.example",
              lastBlocked: sharedTime,
              count: 2,
              lastDevice: "tv.lan"
            )
          ]),
          problems: []
        )
    )
    let interval = try #require(fixture.serverOperator.getRecentBlockedLastInterval)
    #expect(fixture.serverOperator.getRecentBlockedLastClientIp == nil)
    #expect(fixture.serverOperator.getRecentBlockedLastScope == .all)
    #expect(interval.duration == 3600)
    #expect(interval.end == fixedNow)
    #expect(interval.start == fixedNow.addingTimeInterval(-3600))
  }

  @Test("clients keeps both rows when servers name one IP differently")
  func clientsDifferentNamesSameIP() async {
    let fixture = AgentRequestHandlerFixture(permissions: readOnlyPermissions())
    let (home, office) = fixture.configureHomeAndOffice()
    fixture.serverOperator.getDeviceQueryCountsStub = [
      home.id: .success([
        DeviceQueryCount(
          name: "Phone", ipAddress: "10.0.0.5", totalQueries: 10, totalBlocked: 2
        )
      ]),
      office.id: .success([
        DeviceQueryCount(
          name: "Tablet", ipAddress: "10.0.0.5", totalQueries: 5, totalBlocked: 1
        )
      ])
    ]

    let reply = await fixture.handler.handle(AgentRequest(command: .clients, serverID: nil))

    #expect(
      reply
        == .success(
          .clients([
            AgentDevice(
              name: "Phone", ip: "10.0.0.5", queries: 10, blocked: 2, server: "Home"
            ),
            AgentDevice(
              name: "Tablet", ip: "10.0.0.5", queries: 5, blocked: 1, server: "Office"
            )
          ]),
          problems: []
        )
    )
  }

  @Test("clients returns rows from a working server with a failure problem for another")
  func clientsPartialFailure() async {
    let fixture = AgentRequestHandlerFixture(permissions: readOnlyPermissions())
    let (home, office) = fixture.configureHomeAndOffice()
    fixture.serverOperator.getDeviceQueryCountsStub = [
      home.id: .success([
        DeviceQueryCount(
          name: "Phone", ipAddress: "10.0.0.5", totalQueries: 10, totalBlocked: 2
        )
      ]),
      office.id: .failure(.network("down"))
    ]

    let reply = await fixture.handler.handle(AgentRequest(command: .clients, serverID: nil))

    #expect(
      reply
        == .success(
          .clients([
            AgentDevice(
              name: "Phone", ip: "10.0.0.5", queries: 10, blocked: 2, server: nil
            )
          ]),
          problems: [
            AgentProblem(
              server: "Office",
              serverID: office.id,
              message: "Office did not respond. Totals are incomplete.",
              isSkipped: false
            )
          ]
        )
    )
  }

  @Test("clients reports hidden devices when an empty server has queries")
  func clientsHiddenDevices() async {
    let fixture = AgentRequestHandlerFixture(permissions: readOnlyPermissions())
    let (home, office) = fixture.configureHomeAndOffice()
    let device = DeviceQueryCount(
      name: "Phone", ipAddress: "10.0.0.5", totalQueries: 10, totalBlocked: 2
    )
    fixture.serverOperator.getDeviceQueryCountsStub = [
      home.id: .success([device]), office.id: .success([])
    ]
    fixture.serverOperator.getQuerySummaryStub = [
      office.id: .success(QuerySummary(totalQueries: 50, totalBlocked: 0))
    ]

    let reply = await fixture.handler.handle(AgentRequest(command: .clients, serverID: nil))

    #expect(
      reply
        == .success(
          .clients([
            AgentDevice(
              name: "Phone", ip: "10.0.0.5", queries: 10, blocked: 2, server: nil
            )
          ]),
          problems: [
            AgentProblem(
              server: "Office",
              serverID: office.id,
              message: "Office returned no devices. Pi-hole can be set to hide its devices.",
              isSkipped: false
            )
          ]
        )
    )
    #expect(fixture.serverOperator.getQuerySummaryLastScope == .server(office.id))
  }

  @Test("clients with an empty server and zero summary total has no problem")
  func clientsEmptyServerZeroSummary() async {
    let fixture = AgentRequestHandlerFixture(permissions: readOnlyPermissions())
    let (home, office) = fixture.configureHomeAndOffice()
    let device = DeviceQueryCount(
      name: "Phone", ipAddress: "10.0.0.5", totalQueries: 10, totalBlocked: 2
    )
    fixture.serverOperator.getDeviceQueryCountsStub = [
      home.id: .success([device]), office.id: .success([])
    ]
    fixture.serverOperator.getQuerySummaryStub = [
      office.id: .success(QuerySummary(totalQueries: 0, totalBlocked: 0))
    ]

    let reply = await fixture.handler.handle(AgentRequest(command: .clients, serverID: nil))

    #expect(
      reply
        == .success(
          .clients([
            AgentDevice(
              name: "Phone", ip: "10.0.0.5", queries: 10, blocked: 2, server: nil
            )
          ]),
          problems: []
        )
    )
  }

  @Test("clients reports a failure when an empty server's summary fails")
  func clientsEmptyServerSummaryFails() async {
    let fixture = AgentRequestHandlerFixture(permissions: readOnlyPermissions())
    let (home, office) = fixture.configureHomeAndOffice()
    let device = DeviceQueryCount(
      name: "Phone", ipAddress: "10.0.0.5", totalQueries: 10, totalBlocked: 2
    )
    fixture.serverOperator.getDeviceQueryCountsStub = [
      home.id: .success([device]), office.id: .success([])
    ]
    fixture.serverOperator.getQuerySummaryStub = [
      office.id: .failure(.network("down"))
    ]

    let reply = await fixture.handler.handle(AgentRequest(command: .clients, serverID: nil))

    #expect(
      reply
        == .success(
          .clients([
            AgentDevice(
              name: "Phone", ip: "10.0.0.5", queries: 10, blocked: 2, server: nil
            )
          ]),
          problems: [
            AgentProblem(
              server: "Office",
              serverID: office.id,
              message: "Office did not respond. Totals are incomplete.",
              isSkipped: false
            )
          ]
        )
    )
  }

  @Test("blocked starts the empty-list follow-ups together")
  func blockedRunsEmptyListFollowUpsConcurrently() async {
    let fixture = AgentRequestHandlerFixture(permissions: readOnlyPermissions())
    let (home, office) = fixture.configureHomeAndOffice()
    fixture.serverOperator.getRecentBlockedStub = [
      home.id: .success([]),
      office.id: .success([])
    ]
    let gate = CallGate()
    var started = 0
    fixture.serverOperator.getDeviceQueryCountsHandler = { scope in
      guard case .server(let id) = scope else { return [:] }
      started += 1
      if started == 2 {
        gate.releaseAll()
      } else {
        await gate.wait()
      }
      return [
        id: .success([
          DeviceQueryCount(
            name: "Phone", ipAddress: "10.0.0.5", totalQueries: 1, totalBlocked: 0
          )
        ])
      ]
    }

    let task = Task {
      await fixture.handler.handle(
        AgentRequest(command: .blocked(limit: 20), serverID: nil)
      )
    }
    await waitUntil { started == 2 }
    gate.releaseAll()
    let reply = await task.value

    #expect(reply == .success(.blocked([]), problems: []))
    #expect(started == 2)
  }

  @Test("clients starts the empty-list follow-ups together")
  func clientsRunsEmptyListFollowUpsConcurrently() async {
    let fixture = AgentRequestHandlerFixture(permissions: readOnlyPermissions())
    let (home, office) = fixture.configureHomeAndOffice()
    fixture.serverOperator.getDeviceQueryCountsStub = [
      home.id: .success([]),
      office.id: .success([])
    ]
    let gate = CallGate()
    var started = 0
    fixture.serverOperator.getQuerySummaryHandler = { scope in
      guard case .server(let id) = scope else { return [:] }
      started += 1
      if started == 2 {
        gate.releaseAll()
      } else {
        await gate.wait()
      }
      return [id: .success(QuerySummary(totalQueries: 0, totalBlocked: 0))]
    }

    let task = Task {
      await fixture.handler.handle(AgentRequest(command: .clients, serverID: nil))
    }
    await waitUntil { started == 2 }
    gate.releaseAll()
    let reply = await task.value

    #expect(reply == .success(.clients([]), problems: []))
    #expect(started == 2)
  }

  @Test("A raw server error body does not reach the encoded reply")
  func rawServerErrorTextIsNotInReply() async throws {
    let fixture = AgentRequestHandlerFixture(permissions: readOnlyPermissions())
    let (home, office) = fixture.configureHomeAndOffice()
    fixture.serverOperator.getQuerySummaryStub = [
      home.id: .success(QuerySummary(totalQueries: 100, totalBlocked: 10)),
      office.id: .failure(.server(500, "body has secret-token inside"))
    ]

    let reply = await fixture.handler.handle(AgentRequest(command: .stats, serverID: nil))
    let data = try AgentMessageCoding.encode(reply)
    let text = try #require(String(bytes: data, encoding: .utf8))

    #expect(!text.contains("secret-token"))
    if case .success(_, let problems) = reply {
      for problem in problems {
        #expect(!problem.message.contains("secret-token"))
      }
    } else {
      Issue.record("Expected a successful stats reply with a problem")
    }
  }
}

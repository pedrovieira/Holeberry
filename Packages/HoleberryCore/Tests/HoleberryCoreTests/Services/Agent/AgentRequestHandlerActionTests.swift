import Foundation
import HoleberryCoreTestSupport
import Testing

@testable import HoleberryCore

@MainActor
private final class GravityUpdaterBlocking: BlockingControlling {
  let updater: LiveGravityUpdater

  init(updater: LiveGravityUpdater) {
    self.updater = updater
  }

  func applyBlockingChange(
    enabled: Bool,
    duration: TimeInterval?,
    scope: ServerScope
  ) async -> [UUID: Bool] {
    [:]
  }

  func startGravityUpdateIfIdle(scope: ServerScope) -> GravityUpdateStart {
    updater.startUpdateIfIdle(scope: scope)
  }
}

@MainActor
@Suite("AgentRequestHandler actions")
struct AgentRequestHandlerActionTests {
  @Test("pause with seconds applies one blocking change to all servers")
  func pauseWithSeconds() async {
    let fixture = AgentRequestHandlerFixture(permissions: permissions())
    let (home, office) = fixture.configureHomeAndOffice()
    fixture.blocking.applyBlockingChangeStub = [home.id: true, office.id: true]

    let reply = await fixture.handler.handle(
      AgentRequest(command: .pause(seconds: 1200), serverID: nil)
    )

    #expect(reply == .success(.action(message: "Blocking is paused."), problems: []))
    #expect(fixture.blocking.applyBlockingChangeCallCount == 1)
    #expect(fixture.blocking.applyBlockingChangeLastEnabled == false)
    #expect(fixture.blocking.applyBlockingChangeLastDuration == 1200)
    #expect(fixture.blocking.applyBlockingChangeLastScope == .all)
    #expect(fixture.confirming.confirmCallCount == 0)
    #expect(fixture.permissionReadCount == 1)
  }

  @Test("resume with a server ID applies the change to that server only")
  func resumeWithServerID() async {
    let fixture = AgentRequestHandlerFixture(permissions: permissions())
    let (home, _) = fixture.configureHomeAndOffice()
    fixture.blocking.applyBlockingChangeStub = [home.id: true]

    let reply = await fixture.handler.handle(
      AgentRequest(command: .resume, serverID: home.id)
    )

    #expect(reply == .success(.action(message: "Blocking is resumed."), problems: []))
    #expect(fixture.blocking.applyBlockingChangeCallCount == 1)
    #expect(fixture.blocking.applyBlockingChangeLastEnabled == true)
    #expect(fixture.blocking.applyBlockingChangeLastDuration == nil)
    #expect(fixture.blocking.applyBlockingChangeLastScope == .server(home.id))
    #expect(fixture.confirming.confirmCallCount == 0)
  }

  @Test("pause succeeds with a problem when one of two servers fails")
  func pauseOneServerFails() async {
    let fixture = AgentRequestHandlerFixture(permissions: permissions())
    let (home, office) = fixture.configureHomeAndOffice()
    fixture.blocking.applyBlockingChangeStub = [home.id: true, office.id: false]

    let reply = await fixture.handler.handle(
      AgentRequest(command: .pause(seconds: 1200), serverID: nil)
    )

    #expect(
      reply
        == .success(
          .action(message: "Blocking is paused."),
          problems: [
            AgentProblem(
              server: "Office",
              serverID: office.id,
              message: "Office did not apply the change.",
              isSkipped: false
            )
          ]
        )
    )
  }

  @Test("pause failure reply hides URL user info in the server label")
  func pauseFailureReplyHidesURLUserInfoInLabel() async throws {
    let fixture = AgentRequestHandlerFixture(permissions: permissions())
    let server = ServerConfig(
      url: "https://agentuser:agentpass@example.com:badport/path", version: .v6
    )
    fixture.serverOperator.servers = [server]
    fixture.blocking.applyBlockingChangeStub = [server.id: false]

    let reply = await fixture.handler.handle(
      AgentRequest(command: .pause(seconds: 1200), serverID: nil)
    )

    #expect(
      reply
        == .failure(
          AgentError(
            code: .failed,
            message: "https://example.com:badport/path did not apply the change."
          )
        )
    )
    let data = try AgentMessageCoding.encode(reply)
    let text = try #require(String(bytes: data, encoding: .utf8))
    for secret in ["agentuser", "agentpass"] {
      #expect(!text.contains(secret))
    }
  }

  @Test("pause fails when both servers do not apply the change")
  func pauseBothServersFail() async {
    let fixture = AgentRequestHandlerFixture(permissions: permissions())
    let (home, office) = fixture.configureHomeAndOffice()
    fixture.blocking.applyBlockingChangeStub = [home.id: false, office.id: false]

    let reply = await fixture.handler.handle(
      AgentRequest(command: .pause(seconds: 1200), serverID: nil)
    )

    #expect(
      reply
        == .failure(
          AgentError(
            code: .failed,
            message: "Home did not apply the change. Office did not apply the change."
          )
        )
    )
  }

  @Test("resume treats a missing server result as not applied")
  func resumeMissingServerResult() async {
    let fixture = AgentRequestHandlerFixture(permissions: permissions())
    let (home, office) = fixture.configureHomeAndOffice()
    fixture.blocking.applyBlockingChangeStub = [home.id: true]

    let reply = await fixture.handler.handle(
      AgentRequest(command: .resume, serverID: nil)
    )

    #expect(
      reply
        == .success(
          .action(message: "Blocking is resumed."),
          problems: [
            AgentProblem(
              server: "Office",
              serverID: office.id,
              message: "Office did not apply the change.",
              isSkipped: false
            )
          ]
        )
    )
  }

  @Test("pause without an end time asks for confirmation and pauses when allowed")
  func pauseNoEndAllowed() async {
    let fixture = AgentRequestHandlerFixture(permissions: permissions())
    let (home, office) = fixture.configureHomeAndOffice()
    fixture.confirming.confirmStub = .allowed
    fixture.blocking.applyBlockingChangeStub = [home.id: true, office.id: true]

    let reply = await fixture.handler.handle(
      AgentRequest(command: .pause(seconds: nil), serverID: nil)
    )

    #expect(reply == .success(.action(message: "Blocking is paused."), problems: []))
    #expect(fixture.confirming.confirmCalls == [.pauseWithNoEnd])
    #expect(fixture.blocking.applyBlockingChangeCallCount == 1)
    #expect(fixture.blocking.applyBlockingChangeLastEnabled == false)
    #expect(fixture.blocking.applyBlockingChangeLastDuration == nil)
    #expect(fixture.blocking.applyBlockingChangeLastScope == .all)
    #expect(fixture.permissionReadCount == 2)
  }

  @Test("pause without an end time fails declined without a change")
  func pauseNoEndDeclined() async {
    let fixture = AgentRequestHandlerFixture(permissions: permissions())
    _ = fixture.configureHomeAndOffice()
    fixture.confirming.confirmStub = .declined

    let reply = await fixture.handler.handle(
      AgentRequest(command: .pause(seconds: nil), serverID: nil)
    )

    #expect(
      reply
        == .failure(
          AgentError(code: .declined, message: "The user did not allow this action.")
        )
    )
    #expect(fixture.confirming.confirmCalls == [.pauseWithNoEnd])
    #expect(fixture.blocking.applyBlockingChangeCallCount == 0)
  }

  @Test("pause without an end time fails confirmationBusy without a change")
  func pauseNoEndBusy() async {
    let fixture = AgentRequestHandlerFixture(permissions: permissions())
    _ = fixture.configureHomeAndOffice()
    fixture.confirming.confirmStub = .busy

    let reply = await fixture.handler.handle(
      AgentRequest(command: .pause(seconds: nil), serverID: nil)
    )

    #expect(
      reply
        == .failure(
          AgentError(
            code: .confirmationBusy,
            message: "Another request is waiting for the user."
          )
        )
    )
    #expect(fixture.confirming.confirmCalls == [.pauseWithNoEnd])
    #expect(fixture.blocking.applyBlockingChangeCallCount == 0)
  }

  @Test("access going off while confirmation is open denies the pause")
  func accessOffDuringConfirmation() async {
    let fixture = AgentRequestHandlerFixture(permissions: permissions())
    _ = fixture.configureHomeAndOffice()
    fixture.confirming.confirmHandler = { _ in
      fixture.permissions = permissions(isEnabled: false)
      return .allowed
    }

    let reply = await fixture.handler.handle(
      AgentRequest(command: .pause(seconds: nil), serverID: nil)
    )

    #expect(
      reply
        == .failure(
          AgentError(
            code: .accessOff,
            message: "Agent access is off. Turn it on in Holeberry Settings > AI."
          )
        )
    )
    #expect(fixture.blocking.applyBlockingChangeCallCount == 0)
    #expect(fixture.permissionReadCount == 2)
  }

  @Test("a blocking switch going off while confirmation is open denies the pause")
  func blockingSwitchOffDuringConfirmation() async {
    let fixture = AgentRequestHandlerFixture(permissions: permissions())
    _ = fixture.configureHomeAndOffice()
    fixture.confirming.confirmHandler = { _ in
      fixture.permissions = permissions(allowsBlockingChanges: false)
      return .allowed
    }

    let reply = await fixture.handler.handle(
      AgentRequest(command: .pause(seconds: nil), serverID: nil)
    )

    #expect(
      reply
        == .failure(
          AgentError(
            code: .actionNotAllowed,
            message: "This action is not allowed. Change it in Holeberry Settings > AI."
          )
        )
    )
    #expect(fixture.blocking.applyBlockingChangeCallCount == 0)
    #expect(fixture.permissionReadCount == 2)
  }

  @Test("unblock rejects an invalid domain before confirmation and service call")
  func unblockInvalidDomain() async {
    let fixture = AgentRequestHandlerFixture(permissions: permissions())
    _ = fixture.configureHomeAndOffice()

    let reply = await fixture.handler.handle(
      AgentRequest(command: .unblock(domain: "bad domain", seconds: nil), serverID: nil)
    )

    #expect(
      reply
        == .failure(
          AgentError(code: .invalidDomain, message: "This is not a valid domain name.")
        )
    )
    #expect(fixture.confirming.confirmCallCount == 0)
    #expect(fixture.unblocks.unblockCallCount == 0)
    #expect(fixture.permissionReadCount == 1)
  }

  @Test("unblock with seconds calls the unblock service once for all servers")
  func unblockWithSeconds() async {
    let fixture = AgentRequestHandlerFixture(permissions: permissions())
    let (home, office) = fixture.configureHomeAndOffice()
    fixture.unblocks.unblockStub = [
      home.id: .success(.added), office.id: .success(.added)
    ]

    let reply = await fixture.handler.handle(
      AgentRequest(command: .unblock(domain: "example.com", seconds: 600), serverID: nil)
    )

    #expect(
      reply
        == .success(.action(message: "Unblocked example.com."), problems: [])
    )
    #expect(fixture.unblocks.unblockCallCount == 1)
    #expect(
      fixture.unblocks.unblockCalls
        == [UnblockCall(domain: "example.com", duration: 600, scope: .all)]
    )
    #expect(fixture.confirming.confirmCallCount == 0)
    #expect(fixture.permissionReadCount == 1)
  }

  @Test("Example.COM is confirmed, unblocked and reported as example.com")
  func unblockUsesValidatedDomain() async {
    let fixture = AgentRequestHandlerFixture(permissions: permissions())
    let (home, office) = fixture.configureHomeAndOffice()
    fixture.confirming.confirmStub = .allowed
    fixture.unblocks.unblockStub = [
      home.id: .success(.added), office.id: .success(.added)
    ]

    let reply = await fixture.handler.handle(
      AgentRequest(command: .unblock(domain: "Example.COM", seconds: nil), serverID: nil)
    )

    #expect(
      reply
        == .success(.action(message: "Unblocked example.com."), problems: [])
    )
    #expect(fixture.confirming.confirmCalls == [.unblockPermanently(domain: "example.com")])
    #expect(
      fixture.unblocks.unblockCalls
        == [UnblockCall(domain: "example.com", duration: nil, scope: .all)]
    )
  }

  @Test("Example.COM already allowed is reported with the validated domain")
  func unblockAlreadyAllowedUsesValidatedDomain() async throws {
    let fixture = AgentRequestHandlerFixture(permissions: permissions())
    let (home, office) = fixture.configureHomeAndOffice()
    fixture.confirming.confirmStub = .allowed
    fixture.unblocks.unblockStub = [
      home.id: .success(.alreadyPresent(enabled: true)),
      office.id: .success(.alreadyPresent(enabled: true))
    ]

    let reply = await fixture.handler.handle(
      AgentRequest(command: .unblock(domain: "Example.COM", seconds: nil), serverID: nil)
    )

    #expect(
      reply
        == .success(.action(message: "example.com was already allowed."), problems: [])
    )
    #expect(fixture.confirming.confirmCalls == [.unblockPermanently(domain: "example.com")])
    #expect(fixture.unblocks.unblockLastArgs?.domain == "example.com")
  }

  @Test("unblock without seconds asks for confirmation before calling the service")
  func unblockPermanentAllowed() async {
    let fixture = AgentRequestHandlerFixture(permissions: permissions())
    let (home, office) = fixture.configureHomeAndOffice()
    fixture.confirming.confirmStub = .allowed
    fixture.unblocks.unblockStub = [
      home.id: .success(.added), office.id: .success(.added)
    ]

    let reply = await fixture.handler.handle(
      AgentRequest(command: .unblock(domain: "example.com", seconds: nil), serverID: nil)
    )

    #expect(
      reply
        == .success(.action(message: "Unblocked example.com."), problems: [])
    )
    #expect(fixture.confirming.confirmCalls == [.unblockPermanently(domain: "example.com")])
    #expect(
      fixture.unblocks.unblockCalls
        == [UnblockCall(domain: "example.com", duration: nil, scope: .all)]
    )
    #expect(fixture.permissionReadCount == 2)
  }

  @Test("unblock without an end time fails declined and busy without a service call")
  func unblockPermanentDeclinedOrBusy() async {
    for (answer, expected) in [
      (
        AgentConfirmationAnswer.declined,
        AgentError(code: .declined, message: "The user did not allow this action.")
      ),
      (
        AgentConfirmationAnswer.busy,
        AgentError(
          code: .confirmationBusy,
          message: "Another request is waiting for the user."
        )
      )
    ] {
      let fixture = AgentRequestHandlerFixture(permissions: permissions())
      _ = fixture.configureHomeAndOffice()
      fixture.confirming.confirmStub = answer

      let reply = await fixture.handler.handle(
        AgentRequest(command: .unblock(domain: "example.com", seconds: nil), serverID: nil)
      )

      #expect(reply == .failure(expected))
      #expect(fixture.confirming.confirmCalls == [.unblockPermanently(domain: "example.com")])
      #expect(fixture.unblocks.unblockCallCount == 0)
    }
  }

  @Test("a domain unblocks switch going off while confirmation is open denies the unblock")
  func unblockSwitchOffDuringConfirmation() async {
    let fixture = AgentRequestHandlerFixture(permissions: permissions())
    _ = fixture.configureHomeAndOffice()
    fixture.confirming.confirmHandler = { _ in
      fixture.permissions = permissions(allowsDomainUnblocks: false)
      return .allowed
    }

    let reply = await fixture.handler.handle(
      AgentRequest(command: .unblock(domain: "example.com", seconds: nil), serverID: nil)
    )

    #expect(
      reply
        == .failure(
          AgentError(
            code: .actionNotAllowed,
            message: "This action is not allowed. Change it in Holeberry Settings > AI."
          )
        )
    )
    #expect(fixture.unblocks.unblockCallCount == 0)
    #expect(fixture.permissionReadCount == 2)
  }

  @Test("unblock added, renewed and promoted outcomes succeed")
  func unblockChangedOutcomes() async {
    for outcome in [DomainUnblockOutcome.added, .renewed, .promoted] {
      let fixture = AgentRequestHandlerFixture(permissions: permissions())
      let (home, office) = fixture.configureHomeAndOffice()
      fixture.unblocks.unblockStub = [
        home.id: .success(outcome), office.id: .success(outcome)
      ]

      let reply = await fixture.handler.handle(
        AgentRequest(command: .unblock(domain: "example.com", seconds: 600), serverID: nil)
      )

      #expect(
        reply
          == .success(.action(message: "Unblocked example.com."), problems: []),
        "\(outcome)"
      )
    }
  }

  @Test("unblock already allowed on every server succeeds with the already-allowed message")
  func unblockAlreadyAllowed() async {
    let fixture = AgentRequestHandlerFixture(permissions: permissions())
    let (home, office) = fixture.configureHomeAndOffice()
    fixture.unblocks.unblockStub = [
      home.id: .success(.alreadyPresent(enabled: true)),
      office.id: .success(.alreadyPresent(enabled: true))
    ]

    let reply = await fixture.handler.handle(
      AgentRequest(command: .unblock(domain: "example.com", seconds: 600), serverID: nil)
    )

    #expect(
      reply
        == .success(.action(message: "example.com was already allowed."), problems: [])
    )
  }

  @Test("unblock reports a problem when one server does not apply the change")
  func unblockMixedOutcomes() async {
    let cases: [(DomainUnblockOutcome, String)] = [
      (.inProgress, "Another unblock of example.com is running on Office."),
      (
        .alreadyPresent(enabled: false),
        "Office has a disabled allowlist entry for example.com, so it is still blocked. Enable it in Pi-hole."
      ),
      (
        .alreadyPresent(enabled: nil),
        "Office has an allowlist entry for example.com that Holeberry cannot read."
      )
    ]

    for (officeOutcome, message) in cases {
      let fixture = AgentRequestHandlerFixture(permissions: permissions())
      let (home, office) = fixture.configureHomeAndOffice()
      fixture.unblocks.unblockStub = [
        home.id: .success(.added), office.id: .success(officeOutcome)
      ]

      let reply = await fixture.handler.handle(
        AgentRequest(command: .unblock(domain: "example.com", seconds: 600), serverID: nil)
      )

      #expect(
        reply
          == .success(
            .action(message: "Unblocked example.com."),
            problems: [
              AgentProblem(
                server: "Office",
                serverID: office.id,
                message: message,
                isSkipped: false
              )
            ]
          ),
        "\(officeOutcome)"
      )
    }
  }

  @Test("unblock fails with every server text when no server applies the change")
  func unblockAllServersFail() async {
    let cases: [(DomainUnblockOutcome, String)] = [
      (
        .inProgress,
        "Another unblock of example.com is running on Home. Another unblock of example.com is running on Office."
      ),
      (
        .alreadyPresent(enabled: false),
        "Home has a disabled allowlist entry for example.com, so it is still blocked. Enable it in Pi-hole. Office has a disabled allowlist entry for example.com, so it is still blocked. Enable it in Pi-hole."
      ),
      (
        .alreadyPresent(enabled: nil),
        "Home has an allowlist entry for example.com that Holeberry cannot read. Office has an allowlist entry for example.com that Holeberry cannot read."
      )
    ]

    for (outcome, message) in cases {
      let fixture = AgentRequestHandlerFixture(permissions: permissions())
      let (home, office) = fixture.configureHomeAndOffice()
      fixture.unblocks.unblockStub = [
        home.id: .success(outcome), office.id: .success(outcome)
      ]

      let reply = await fixture.handler.handle(
        AgentRequest(command: .unblock(domain: "example.com", seconds: 600), serverID: nil)
      )

      #expect(
        reply == .failure(AgentError(code: .failed, message: message)),
        "\(outcome)"
      )
    }
  }

  @Test("unblock treats a missing result as a problem that is not skipped")
  func unblockMissingResult() async {
    let fixture = AgentRequestHandlerFixture(permissions: permissions())
    let (home, office) = fixture.configureHomeAndOffice()
    fixture.unblocks.unblockStub = [home.id: .success(.added)]

    let reply = await fixture.handler.handle(
      AgentRequest(command: .unblock(domain: "example.com", seconds: 600), serverID: nil)
    )

    #expect(
      reply
        == .success(
          .action(message: "Unblocked example.com."),
          problems: [
            AgentProblem(
              server: "Office",
              serverID: office.id,
              message: "Office did not apply the change.",
              isSkipped: false
            )
          ]
        )
    )
  }

  @Test("unblock fails when every server result is missing")
  func unblockAllResultsMissing() async {
    let fixture = AgentRequestHandlerFixture(permissions: permissions())
    _ = fixture.configureHomeAndOffice()

    let reply = await fixture.handler.handle(
      AgentRequest(command: .unblock(domain: "example.com", seconds: 600), serverID: nil)
    )

    #expect(
      reply
        == .failure(
          AgentError(
            code: .failed,
            message: "Home did not apply the change. Office did not apply the change."
          )
        )
    )
  }

  @Test("unblock uses the fixed failure text for a server error")
  func unblockServerError() async throws {
    let fixture = AgentRequestHandlerFixture(permissions: permissions())
    let (home, office) = fixture.configureHomeAndOffice()
    fixture.unblocks.unblockStub = [
      home.id: .success(.added),
      office.id: .failure(.server(500, "body has secret-token inside"))
    ]

    let reply = await fixture.handler.handle(
      AgentRequest(command: .unblock(domain: "example.com", seconds: 600), serverID: nil)
    )

    #expect(
      reply
        == .success(
          .action(message: "Unblocked example.com."),
          problems: [
            AgentProblem(
              server: "Office",
              serverID: office.id,
              message: "Office gave an answer that Holeberry cannot use.",
              isSkipped: false
            )
          ]
        )
    )
    let data = try AgentMessageCoding.encode(reply)
    let text = try #require(String(bytes: data, encoding: .utf8))
    #expect(!text.contains("secret-token"))
  }

  @Test("updateGravity replies before the task ends and reports outcomes once")
  func updateGravityStarted() async {
    let fixture = AgentRequestHandlerFixture(permissions: permissions())
    let (home, office) = fixture.configureHomeAndOffice()
    let gate = CallGate()
    let outcomes: [UUID: GravityUpdateOutcome] = [
      home.id: .succeeded,
      office.id: .failed(.network("down"))
    ]
    let gravityTask = Task {
      await gate.wait()
      return outcomes
    }
    fixture.blocking.startGravityUpdateIfIdleStub = .started(gravityTask)

    let reply = await fixture.handler.handle(
      AgentRequest(command: .updateGravity, serverID: nil)
    )

    #expect(
      reply
        == .success(.action(message: "Gravity update started."), problems: [])
    )
    #expect(fixture.blocking.startGravityUpdateIfIdleCallCount == 1)
    #expect(fixture.blocking.startGravityUpdateIfIdleLastScope == .all)
    #expect(fixture.gravityOutcomes.calls.isEmpty)
    await waitUntil { gate.waitingCount == 1 }
    #expect(fixture.gravityOutcomes.calls.isEmpty)
    gate.releaseAll()
    await waitUntil { fixture.gravityOutcomes.calls.count == 1 }
    #expect(fixture.gravityOutcomes.calls == [outcomes])
    await settle()
    #expect(fixture.gravityOutcomes.calls.count == 1)
  }

  @Test("updateGravity already running succeeds without reporting outcomes")
  func updateGravityAlreadyRunning() async {
    let fixture = AgentRequestHandlerFixture(permissions: permissions())
    _ = fixture.configureHomeAndOffice()
    fixture.blocking.startGravityUpdateIfIdleStub = .alreadyRunning

    let reply = await fixture.handler.handle(
      AgentRequest(command: .updateGravity, serverID: nil)
    )

    #expect(
      reply
        == .success(
          .action(message: "A Gravity update is already running."),
          problems: []
        )
    )
    await settle()
    #expect(fixture.gravityOutcomes.calls.isEmpty)
  }

  @Test("updateGravity busy fails with gravityBusy without reporting outcomes")
  func updateGravityBusy() async {
    let fixture = AgentRequestHandlerFixture(permissions: permissions())
    _ = fixture.configureHomeAndOffice()
    fixture.blocking.startGravityUpdateIfIdleStub = .busy

    let reply = await fixture.handler.handle(
      AgentRequest(command: .updateGravity, serverID: nil)
    )

    #expect(
      reply
        == .failure(
          AgentError(
            code: .gravityBusy,
            message: "Another Gravity update is running. Try again when it ends."
          )
        )
    )
    await settle()
    #expect(fixture.gravityOutcomes.calls.isEmpty)
  }

  @Test("updateGravity on v5 only is unsupported and does not start")
  func updateGravityUnsupported() async {
    let fixture = AgentRequestHandlerFixture(permissions: permissions())
    _ = fixture.configureHomeAndOffice(homeVersion: .v5, officeVersion: .v5)

    let reply = await fixture.handler.handle(
      AgentRequest(command: .updateGravity, serverID: nil)
    )

    #expect(
      reply
        == .failure(
          AgentError(
            code: .unsupported,
            message: "Home does not support this action. Office does not support this action."
          )
        )
    )
    #expect(fixture.blocking.startGravityUpdateIfIdleCallCount == 0)
    #expect(fixture.gravityOutcomes.calls.isEmpty)
  }

  @Test("updateGravity on v5 and v6 skips the v5 server and still completes")
  func updateGravityMixedServers() async throws {
    let fixture = AgentRequestHandlerFixture(permissions: permissions())
    let (home, office) = fixture.configureHomeAndOffice(homeVersion: .v6, officeVersion: .v5)
    let outcomes: [UUID: GravityUpdateOutcome] = [home.id: .succeeded]
    fixture.blocking.startGravityUpdateIfIdleStub = .started(Task { outcomes })

    let reply = await fixture.handler.handle(
      AgentRequest(command: .updateGravity, serverID: nil)
    )

    #expect(
      reply
        == .success(
          .action(message: "Gravity update started."),
          problems: [
            AgentProblem(
              server: "Office",
              serverID: office.id,
              message: "Office does not support this action.",
              isSkipped: true
            )
          ]
        )
    )
    #expect(fixture.blocking.startGravityUpdateIfIdleLastScope == .server(home.id))
    let data = try AgentMessageCoding.encode(reply)
    let object = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
    #expect(object["complete"] as? Bool == true)
    await waitUntil { fixture.gravityOutcomes.calls.count == 1 }
    #expect(fixture.gravityOutcomes.calls == [outcomes])
  }

  @Test("updateGravity reports already running for a supported server with another unsupported")
  func updateGravityAlreadyRunningWithUnsupportedServer() async {
    let serverOperator = MockServerOperator()
    let home = ServerConfig(label: "Home", url: "http://home.lan", version: .v6)
    let office = ServerConfig(label: "Office", url: "http://office.lan", version: .v5)
    serverOperator.servers = [home, office]
    serverOperator.getQuerySummaryStub = [
      home.id: .success(QuerySummary(totalQueries: 0, totalBlocked: 0)),
      office.id: .success(QuerySummary(totalQueries: 0, totalBlocked: 0))
    ]
    serverOperator.refreshBlocklistsStub = [home.id: .success(())]
    let gate = CallGate()
    defer { gate.releaseAll() }
    serverOperator.refreshBlocklistsGate = { await gate.wait() }
    let watchdog = SleepRecorder()
    let triggerTimeout: TimeInterval = 15 * 60
    let updater = LiveGravityUpdater(
      serverOperator: serverOperator,
      sleep: { duration in
        if duration == triggerTimeout {
          try await watchdog.sleep(duration)
        }
      },
      gravityTriggerTimeout: triggerTimeout
    )
    let outcomes = GravityOutcomeRecorder()
    let handler = AgentRequestHandler(
      serverOperator: serverOperator,
      blocking: GravityUpdaterBlocking(updater: updater),
      unblocks: MockDomainUnblocking(),
      confirming: MockAgentConfirming(),
      permissions: { permissions() },
      onGravityOutcomes: { outcomes.record($0) }
    )
    let first = Task { await updater.updateAndWait(scope: .server(home.id)) }
    await waitUntil { gate.waitingCount == 1 }

    let reply = await handler.handle(
      AgentRequest(command: .updateGravity, serverID: nil)
    )

    #expect(
      reply
        == .success(
          .action(message: "A Gravity update is already running."),
          problems: [
            AgentProblem(
              server: "Office",
              serverID: office.id,
              message: "Office does not support this action.",
              isSkipped: true
            )
          ]
        )
    )
    gate.releaseAll()
    _ = await first.value
  }

  @Test("updateGravity with a v6 server ID excludes a v5 server from problems")
  func updateGravityScopedToSupportedServer() async {
    let fixture = AgentRequestHandlerFixture(permissions: permissions())
    let (home, _) = fixture.configureHomeAndOffice(homeVersion: .v6, officeVersion: .v5)
    let outcomes: [UUID: GravityUpdateOutcome] = [home.id: .succeeded]
    fixture.blocking.startGravityUpdateIfIdleStub = .started(Task { outcomes })

    let reply = await fixture.handler.handle(
      AgentRequest(command: .updateGravity, serverID: home.id)
    )

    #expect(
      reply
        == .success(.action(message: "Gravity update started."), problems: [])
    )
    #expect(fixture.blocking.startGravityUpdateIfIdleLastScope == .server(home.id))
    await waitUntil { fixture.gravityOutcomes.calls.count == 1 }
  }

  @Test("pause without an end time includes a server added during confirmation")
  func pauseNoEndServerAddedDuringConfirmation() async {
    let fixture = AgentRequestHandlerFixture(permissions: permissions())
    let (home, office) = fixture.configureHomeAndOffice()
    let added = ServerConfig(label: "Added", url: "http://added.lan", version: .v6)
    fixture.confirming.confirmHandler = { _ in
      fixture.serverOperator.servers = [home, office, added]
      return .allowed
    }
    fixture.blocking.applyBlockingChangeStub = [
      home.id: true, office.id: true, added.id: false
    ]

    let reply = await fixture.handler.handle(
      AgentRequest(command: .pause(seconds: nil), serverID: nil)
    )

    #expect(
      reply
        == .success(
          .action(message: "Blocking is paused."),
          problems: [
            AgentProblem(
              server: "Added",
              serverID: added.id,
              message: "Added did not apply the change.",
              isSkipped: false
            )
          ]
        )
    )
    #expect(fixture.blocking.applyBlockingChangeLastScope == .all)
  }

  @Test("pause without an end time leaves out a server removed during confirmation")
  func pauseNoEndServerRemovedDuringConfirmation() async {
    let fixture = AgentRequestHandlerFixture(permissions: permissions())
    let (home, office) = fixture.configureHomeAndOffice()
    fixture.confirming.confirmHandler = { _ in
      fixture.serverOperator.servers = [home]
      return .allowed
    }
    fixture.blocking.applyBlockingChangeStub = [home.id: true, office.id: false]

    let reply = await fixture.handler.handle(
      AgentRequest(command: .pause(seconds: nil), serverID: nil)
    )

    #expect(reply == .success(.action(message: "Blocking is paused."), problems: []))
    #expect(fixture.blocking.applyBlockingChangeLastScope == .all)
  }

  @Test("unblock without an end time rejects a server removed during confirmation")
  func unblockNoEndServerRemovedDuringConfirmation() async {
    let fixture = AgentRequestHandlerFixture(permissions: permissions())
    let (home, office) = fixture.configureHomeAndOffice()
    fixture.confirming.confirmHandler = { _ in
      fixture.serverOperator.servers = [office]
      return .allowed
    }
    fixture.unblocks.unblockStub = [
      home.id: .success(.added), office.id: .success(.added)
    ]

    let reply = await fixture.handler.handle(
      AgentRequest(command: .unblock(domain: "example.com", seconds: nil), serverID: home.id)
    )

    #expect(
      reply
        == .failure(
          AgentError(
            code: .unknownServer,
            message: #"No server has this ID. Run "holeberry servers" to see the IDs."#
          )
        )
    )
    #expect(fixture.unblocks.unblockCallCount == 0)
  }

  @Test("The first permission check denies control actions before any service call")
  func firstPermissionCheckDeniesActions() async {
    let allActions: [AgentCommand] = [
      .pause(seconds: 60),
      .resume,
      .unblock(domain: "example.com", seconds: 60),
      .updateGravity
    ]
    var cases: [(AgentPermissions, AgentCommand)] = []
    for command in allActions {
      cases.append((permissions(isEnabled: false), command))
      cases.append((permissions(level: .readOnly), command))
    }
    cases.append((permissions(allowsBlockingChanges: false), .pause(seconds: 60)))
    cases.append((permissions(allowsBlockingChanges: false), .resume))
    cases.append(
      (
        permissions(allowsDomainUnblocks: false),
        .unblock(domain: "example.com", seconds: 60)
      )
    )
    cases.append((permissions(allowsGravityUpdates: false), .updateGravity))

    for (denied, command) in cases {
      let fixture = AgentRequestHandlerFixture(permissions: denied)
      _ = fixture.configureHomeAndOffice()
      guard let expected = denied.denial(for: command) else {
        Issue.record("Expected a permission denial for \(command)")
        continue
      }

      let reply = await fixture.handler.handle(AgentRequest(command: command, serverID: nil))

      #expect(reply == .failure(expected))
      #expect(fixture.blocking.applyBlockingChangeCallCount == 0)
      #expect(fixture.blocking.startGravityUpdateIfIdleCallCount == 0)
      #expect(fixture.unblocks.unblockCallCount == 0)
      #expect(fixture.confirming.confirmCallCount == 0)
      #expect(fixture.permissionReadCount == 1)
    }
  }
}

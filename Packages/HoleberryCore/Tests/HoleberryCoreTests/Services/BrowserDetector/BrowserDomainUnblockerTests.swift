import Foundation
import HoleberryCoreTestSupport
import Testing

@testable import HoleberryCore

@MainActor
@Suite("Browser domain unblock workflow")
struct BrowserDomainUnblockerTests {
  private let now = Date(timeIntervalSince1970: 1_700_000_000)
  private let clientIP = "192.168.1.50"

  @Test func capturesScopeAndWritesBothWhenApexIsBlocked() async throws {
    let fixture = makeWorkflow()
    let ids = Set(fixture.servers.servers.map(\.id))
    let first = try #require(fixture.servers.servers.first?.id)
    fixture.servers.servers[0].label = "Kitchen"
    fixture.history.getDomainQueryHistoryStub["example.com"]?[first] = .success(history(.ruleBlocked))
    for id in ids {
      fixture.history.getDomainQueryHistoryStub["www.example.com"]?[id] = .success(
        history(.permitted, domain: "www.example.com"))
    }
    fixture.unblocks.unblockHostnameHandler = { _, _ in
      Dictionary(uniqueKeysWithValues: ids.map { ($0, .success(.added)) })
    }

    let result = await fixture.workflow.unblock(domain: "www.example.com", duration: 300)

    #expect(result.outcome == .processed)
    #expect(result.requestedDomain == "www.example.com")
    #expect(result.candidateDomains == ["example.com", "www.example.com"])
    #expect(result.allowedDomains.isEmpty)
    #expect(result.partnerSkippedDomains.isEmpty)
    #expect(result.clientIP == clientIP)
    #expect(result.serverLabels[first] == "Kitchen")
    #expect(Set(result.serverLabels.keys) == ids)
    #expect(fixture.history.getDomainQueryHistoryLastArgs?.domains == result.candidateDomains)
    #expect(fixture.history.getDomainQueryHistoryLastArgs?.forClientIP == clientIP)
    #expect(
      fixture.history.getDomainQueryHistoryLastArgs?.interval
        == DateInterval(start: now.addingTimeInterval(-900), end: now))
    #expect(fixture.unblocks.unblockHostnameCalls.map(\.hostname) == ["example.com", "www.example.com"])
    #expect(result.mutations["www.example.com"] != nil)
    #expect(fixture.unblocks.unblockHostnameCalls.allSatisfy { $0.duration == 300 })
    #expect(try result.checks["example.com"]?[first]?.get() == .ruleBlocked)
    #expect(try result.checks["www.example.com"]?[first]?.get() == .permitted)
  }

  @Test func bothBlockedHostnamesAreMutatedIndependently() async throws {
    let fixture = makeWorkflow()
    let id = try #require(fixture.servers.servers.first?.id)
    for domain in ["example.com", "www.example.com"] {
      fixture.history.getDomainQueryHistoryStub[domain]?[id] = .success(history(.ruleBlocked, domain: domain))
    }

    let result = await fixture.workflow.unblock(domain: "EXAMPLE.COM.", duration: nil)

    #expect(result.outcome == .processed)
    #expect(fixture.unblocks.unblockHostnameCallCount == 2)
    #expect(fixture.unblocks.unblockHostnameCalls.map(\.hostname) == ["example.com", "www.example.com"])
    #expect(fixture.unblocks.unblockHostnameCalls.allSatisfy { $0.duration == nil })
    #expect(result.mutations.count == 2)
  }

  @Test(arguments: [DomainQueryHandling.ruleBlocked, .upstreamBlocked, .inconclusive])
  func nonAllowEvidenceUnblocksNormally(handling: DomainQueryHandling) async throws {
    let fixture = makeWorkflow()
    for id in fixture.servers.servers.map(\.id) {
      fixture.history.getDomainQueryHistoryStub["example.com"]?[id] = .success(history(handling))
    }
    let result = await fixture.workflow.unblock(domain: "example.com", duration: 300)
    #expect(result.outcome == .processed)
    #expect(fixture.unblocks.unblockHostnameCallCount == 2)
  }

  @Test func noHistoryUnblocksNormally() async {
    let fixture = makeWorkflow()
    let result = await fixture.workflow.unblock(domain: "example.com", duration: 60)
    #expect(result.outcome == .processed)
    #expect(fixture.unblocks.unblockHostnameCallCount == 2)
    #expect(result.checks.count == 2)
    #expect(result.allowedDomains.isEmpty)
  }

  @Test(arguments: [DomainUnblockOutcome.renewed, .promoted])
  func ownedRecordWithAllowedQueriesStillRenewsAndPromotes(outcome: DomainUnblockOutcome) async {
    let fixture = makeWorkflow()
    fixture.unblocks.ownedHostnames = ["example.com", "www.example.com"]
    for domain in ["example.com", "www.example.com"] {
      for id in fixture.servers.servers.map(\.id) {
        fixture.history.getDomainQueryHistoryStub[domain]?[id] = .success(history(.permitted, domain: domain))
        fixture.unblocks.unblockHostnameStub[id] = .success(outcome)
      }
    }

    let result = await fixture.workflow.unblock(
      domain: "example.com", duration: outcome == .promoted ? nil : 1800)

    #expect(result.outcome == .processed)
    #expect(result.allowedDomains.isEmpty)
    #expect(fixture.unblocks.unblockHostnameCallCount == 2)
    #expect(Set(result.mutations.keys) == ["example.com", "www.example.com"])
  }

  @Test func ownershipExpiringDuringHistoryReadStillWrites() async {
    let fixture = makeWorkflow()
    fixture.unblocks.ownedHostnames = ["example.com"]
    for id in fixture.servers.servers.map(\.id) {
      fixture.history.getDomainQueryHistoryStub["example.com"]?[id] = .success(history(.permitted))
    }
    fixture.history.getDomainQueryHistoryHandler = { _, _, _ in
      // The temporary unblock expires while the history read is in flight.
      fixture.unblocks.ownedHostnames = []
      return fixture.history.getDomainQueryHistoryStub
    }

    let result = await fixture.workflow.unblock(domain: "example.com", duration: 1800)

    #expect(result.allowedDomains.isEmpty)
    #expect(result.partnerSkippedDomains.isEmpty)
    #expect(fixture.unblocks.unblockHostnameCalls.map(\.hostname) == ["example.com", "www.example.com"])
  }

  enum OwnedPartnerEvidence: CaseIterable {
    case incomplete, failed, noHistory
  }

  @Test(arguments: OwnedPartnerEvidence.allCases)
  func ownedAllowDoesNotSkipPartner(partner: OwnedPartnerEvidence) async {
    let fixture = makeWorkflow()
    fixture.unblocks.ownedHostnames = ["example.com"]
    for id in fixture.servers.servers.map(\.id) {
      fixture.history.getDomainQueryHistoryStub["example.com"]?[id] = .success(history(.permitted))
      switch partner {
      case .incomplete:
        fixture.history.getDomainQueryHistoryStub["www.example.com"]?[id] = .success(
          DomainQueryHistory(entries: [], isComplete: false))
      case .failed:
        fixture.history.getDomainQueryHistoryStub["www.example.com"]?[id] = .failure(.network("offline"))
      case .noHistory:
        fixture.history.getDomainQueryHistoryStub["www.example.com"]?[id] = .success(
          DomainQueryHistory(entries: [], isComplete: true))
      }
    }

    let result = await fixture.workflow.unblock(domain: "example.com", duration: 300)

    #expect(result.outcome == .processed)
    #expect(result.allowedDomains.isEmpty)
    #expect(result.partnerSkippedDomains.isEmpty)
    #expect(fixture.unblocks.unblockHostnameCalls.map(\.hostname) == ["example.com", "www.example.com"])
  }

  @Test func ownedApexWithPartnerAllowSkipsPartner() async {
    let fixture = makeWorkflow()
    fixture.unblocks.ownedHostnames = ["example.com"]
    for id in fixture.servers.servers.map(\.id) {
      fixture.history.getDomainQueryHistoryStub["example.com"]?[id] = .success(history(.permitted))
      fixture.history.getDomainQueryHistoryStub["www.example.com"]?[id] = .success(
        history(.permitted, domain: "www.example.com"))
      fixture.unblocks.unblockHostnameStub[id] = .success(.renewed)
    }

    let result = await fixture.workflow.unblock(domain: "example.com", duration: 300)

    #expect(result.outcome == .processed)
    #expect(result.allowedDomains == ["www.example.com"])
    #expect(result.partnerSkippedDomains.isEmpty)
    #expect(fixture.unblocks.unblockHostnameCalls.map(\.hostname) == ["example.com"])
  }

  @Test func ownedSiblingOnlyIsWritten() async {
    let fixture = makeWorkflow()
    fixture.unblocks.ownedHostnames = ["www.example.com"]
    for domain in ["example.com", "www.example.com"] {
      for id in fixture.servers.servers.map(\.id) {
        fixture.history.getDomainQueryHistoryStub[domain]?[id] = .success(history(.permitted, domain: domain))
      }
    }

    let result = await fixture.workflow.unblock(domain: "example.com", duration: 1800)

    #expect(result.outcome == .processed)
    #expect(result.allowedDomains == ["example.com"])
    #expect(
      fixture.unblocks.unblockHostnameCalls
        == [UnblockHostnameCall(hostname: "www.example.com", duration: 1800)])
  }

  @Test func existingSiblingCannotHideAllowedDiagnostic() async {
    let fixture = makeWorkflow()
    for id in fixture.servers.servers.map(\.id) {
      fixture.history.getDomainQueryHistoryStub["example.com"]?[id] = .success(history(.permitted))
      fixture.history.getDomainQueryHistoryStub["www.example.com"]?[id] = .success(
        DomainQueryHistory(entries: [], isComplete: false))
      fixture.unblocks.unblockHostnameStub[id] = .success(.alreadyPresent(enabled: true))
    }
    let result = await fixture.workflow.unblock(domain: "example.com", duration: 60)
    #expect(result.outcome == .notBlocked)
    #expect(result.allowedDomains == ["example.com"])
    #expect(result.partnerSkippedDomains == ["www.example.com"])
    #expect(result.mutations.isEmpty)
    #expect(fixture.unblocks.unblockHostnameCallCount == 0)
  }

  @Test func busySiblingCannotHideAllowedDiagnostic() async {
    let fixture = makeWorkflow()
    for id in fixture.servers.servers.map(\.id) {
      fixture.history.getDomainQueryHistoryStub["example.com"]?[id] = .success(history(.permitted))
      fixture.history.getDomainQueryHistoryStub["www.example.com"]?[id] = .success(
        DomainQueryHistory(entries: [], isComplete: false))
      fixture.unblocks.unblockHostnameStub[id] = .success(.inProgress)
    }
    let result = await fixture.workflow.unblock(domain: "example.com", duration: 60)
    #expect(result.outcome == .notBlocked)
    #expect(result.allowedDomains == ["example.com"])
    #expect(result.partnerSkippedDomains == ["www.example.com"])
    #expect(result.mutations.isEmpty)
    #expect(fixture.unblocks.unblockHostnameCallCount == 0)
  }

  enum PartnerEvidence: CaseIterable {
    case noHistory, inconclusive, failed, missing, mixedAcrossServers
  }

  @Test(arguments: PartnerEvidence.allCases)
  func allowedSiteSkipsPartnerRegardlessOfPartnerEvidence(partner: PartnerEvidence) async throws {
    let fixture = makeWorkflow()
    let first = try #require(fixture.servers.servers.first?.id)
    let second = try #require(fixture.servers.servers.last?.id)
    for id in [first, second] {
      fixture.history.getDomainQueryHistoryStub["example.com"]?[id] = .success(history(.permitted))
    }
    switch partner {
    case .noHistory:
      for id in [first, second] {
        fixture.history.getDomainQueryHistoryStub["www.example.com"]?[id] = .success(
          DomainQueryHistory(entries: [], isComplete: true))
      }
    case .inconclusive:
      for id in [first, second] {
        fixture.history.getDomainQueryHistoryStub["www.example.com"]?[id] = .success(
          DomainQueryHistory(entries: [], isComplete: false))
      }
    case .failed:
      for id in [first, second] {
        fixture.history.getDomainQueryHistoryStub["www.example.com"]?[id] = .failure(.network("offline"))
      }
    case .missing:
      fixture.history.getDomainQueryHistoryStub["www.example.com"] = nil
    case .mixedAcrossServers:
      fixture.history.getDomainQueryHistoryStub["www.example.com"]?[first] = .success(
        DomainQueryHistory(entries: [], isComplete: false))
      fixture.history.getDomainQueryHistoryStub["www.example.com"]?[second] = .failure(.network("offline"))
    }

    let result = await fixture.workflow.unblock(domain: "example.com", duration: 300)

    #expect(result.outcome == .notBlocked)
    #expect(result.allowedDomains == ["example.com"])
    #expect(result.partnerSkippedDomains == ["www.example.com"])
    #expect(result.mutations.isEmpty)
    #expect(fixture.unblocks.unblockHostnameCallCount == 0)
  }

  @Test(arguments: [DomainQueryHandling.ruleBlocked, .upstreamBlocked])
  func blockedPartnerForcesBothHostnamesToBeWritten(denial: DomainQueryHandling) async {
    let fixture = makeWorkflow()
    for id in fixture.servers.servers.map(\.id) {
      fixture.history.getDomainQueryHistoryStub["example.com"]?[id] = .success(history(.permitted))
      fixture.history.getDomainQueryHistoryStub["www.example.com"]?[id] = .success(
        history(denial, domain: "www.example.com"))
    }

    let result = await fixture.workflow.unblock(domain: "example.com", duration: 300)

    #expect(result.outcome == .processed)
    #expect(result.allowedDomains.isEmpty)
    #expect(result.partnerSkippedDomains.isEmpty)
    #expect(fixture.unblocks.unblockHostnameCalls.map(\.hostname) == ["example.com", "www.example.com"])
  }

  @Test func blockedApexForcesAllowedPartnerToBeWritten() async {
    let fixture = makeWorkflow()
    for id in fixture.servers.servers.map(\.id) {
      fixture.history.getDomainQueryHistoryStub["example.com"]?[id] = .success(history(.ruleBlocked))
      fixture.history.getDomainQueryHistoryStub["www.example.com"]?[id] = .success(
        history(.permitted, domain: "www.example.com"))
    }

    let result = await fixture.workflow.unblock(domain: "example.com", duration: 300)

    #expect(result.outcome == .processed)
    #expect(result.allowedDomains.isEmpty)
    #expect(result.partnerSkippedDomains.isEmpty)
    #expect(fixture.unblocks.unblockHostnameCalls.map(\.hostname) == ["example.com", "www.example.com"])
  }

  @Test func ownedPartnerOfAllowedHostnameIsWritten() async {
    let fixture = makeWorkflow()
    fixture.unblocks.ownedHostnames = ["www.example.com"]
    for id in fixture.servers.servers.map(\.id) {
      fixture.history.getDomainQueryHistoryStub["example.com"]?[id] = .success(history(.permitted))
    }

    let result = await fixture.workflow.unblock(domain: "example.com", duration: 300)

    #expect(result.outcome == .processed)
    #expect(result.allowedDomains == ["example.com"])
    #expect(result.partnerSkippedDomains.isEmpty)
    #expect(fixture.unblocks.unblockHostnameCalls.map(\.hostname) == ["www.example.com"])
  }

  @Test func deniedHostnameOnAnotherServerPreventsPartnerSkip() async throws {
    let fixture = makeWorkflow()
    let first = try #require(fixture.servers.servers.first?.id)
    let second = try #require(fixture.servers.servers.last?.id)
    fixture.history.getDomainQueryHistoryStub["example.com"]?[first] = .success(history(.permitted))
    fixture.history.getDomainQueryHistoryStub["example.com"]?[second] = .success(history(.ruleBlocked))

    let result = await fixture.workflow.unblock(domain: "example.com", duration: 300)

    #expect(result.outcome == .processed)
    #expect(result.allowedDomains.isEmpty)
    #expect(result.partnerSkippedDomains.isEmpty)
    #expect(fixture.unblocks.unblockHostnameCalls.map(\.hostname) == ["example.com", "www.example.com"])
  }

  @Test(arguments: [DomainQueryHandling.ruleBlocked, .upstreamBlocked])
  func allowAndDenyForOneHostnameIsWritten(denial: DomainQueryHandling) async throws {
    let fixture = makeWorkflow()
    let first = try #require(fixture.servers.servers.first?.id)
    let second = try #require(fixture.servers.servers.last?.id)
    fixture.history.getDomainQueryHistoryStub["192.168.1.1"]?[first] = .success(
      history(.permitted, domain: "192.168.1.1"))
    fixture.history.getDomainQueryHistoryStub["192.168.1.1"]?[second] = .success(
      history(denial, domain: "192.168.1.1"))

    let result = await fixture.workflow.unblock(domain: "192.168.1.1", duration: 300)

    #expect(result.outcome == .processed)
    #expect(result.allowedDomains.isEmpty)
    #expect(fixture.unblocks.unblockHostnameCalls.map(\.hostname) == ["192.168.1.1"])
    #expect(result.mutations["192.168.1.1"] != nil)
  }

  enum OtherServerEvidence: CaseIterable {
    case noHistory, failed, incomplete, missing
  }

  @Test func allowOnSingleServerSkipsAllMutations() async throws {
    let fixture = makeWorkflow()
    fixture.servers.servers.removeLast()
    let id = try #require(fixture.servers.servers.first?.id)
    for domain in ["example.com", "www.example.com"] {
      fixture.history.getDomainQueryHistoryStub[domain]?[id] = .success(history(.permitted, domain: domain))
    }

    let result = await fixture.workflow.unblock(domain: "example.com", duration: 300)

    #expect(result.outcome == .notBlocked)
    #expect(result.allowedDomains == ["example.com", "www.example.com"])
    #expect(result.mutations.isEmpty)
    #expect(fixture.unblocks.unblockHostnameCallCount == 0)
  }

  @Test func removedServerEvidenceCannotSkipWrite() async {
    let fixture = makeWorkflow()
    fixture.servers.servers.removeLast()
    let id = fixture.servers.servers[0].id
    for domain in ["example.com", "www.example.com"] {
      fixture.history.getDomainQueryHistoryStub[domain]?[id] = .success(history(.permitted, domain: domain))
    }
    fixture.history.getDomainQueryHistoryHandler = { _, _, _ in
      // The only server with ALLOW evidence is deleted during the read.
      fixture.servers.servers.removeAll { $0.id == id }
      return fixture.history.getDomainQueryHistoryStub
    }

    let result = await fixture.workflow.unblock(domain: "example.com", duration: 300)

    #expect(result.allowedDomains.isEmpty)
    #expect(fixture.unblocks.unblockHostnameCalls.map(\.hostname) == ["example.com", "www.example.com"])
  }

  @Test func changedServerURLCannotSkipWrite() async {
    let fixture = makeWorkflow()
    fixture.servers.servers.removeLast()
    let id = fixture.servers.servers[0].id
    for domain in ["example.com", "www.example.com"] {
      fixture.history.getDomainQueryHistoryStub[domain]?[id] = .success(history(.permitted, domain: domain))
    }
    fixture.history.getDomainQueryHistoryHandler = { _, _, _ in
      // The server that produced ALLOW now points at a different instance.
      fixture.servers.servers[0].url = "http://moved.local"
      return fixture.history.getDomainQueryHistoryStub
    }

    let result = await fixture.workflow.unblock(domain: "example.com", duration: 300)

    #expect(result.allowedDomains.isEmpty)
    #expect(fixture.unblocks.unblockHostnameCalls.map(\.hostname) == ["example.com", "www.example.com"])
  }

  @Test("One server's ALLOW for this client is sufficient", arguments: OtherServerEvidence.allCases)
  func allowOnOneServerIsEnough(otherEvidence: OtherServerEvidence) async throws {
    let fixture = makeWorkflow()
    let first = try #require(fixture.servers.servers.first?.id)
    let second = try #require(fixture.servers.servers.last?.id)
    fixture.history.getDomainQueryHistoryStub["example.com"]?[first] = .success(history(.permitted))
    for id in fixture.servers.servers.map(\.id) {
      fixture.history.getDomainQueryHistoryStub["www.example.com"]?[id] = .success(
        DomainQueryHistory(entries: [], isComplete: false))
    }
    switch otherEvidence {
    case .noHistory:
      break
    case .failed:
      fixture.history.getDomainQueryHistoryStub["example.com"]?[second] = .failure(.network("offline"))
    case .incomplete:
      fixture.history.getDomainQueryHistoryStub["example.com"]?[second] = .success(
        DomainQueryHistory(entries: [], isComplete: false))
    case .missing:
      fixture.history.getDomainQueryHistoryStub["example.com"]?[second] = nil
    }

    let result = await fixture.workflow.unblock(domain: "example.com", duration: 60)

    #expect(result.outcome == .notBlocked)
    #expect(result.allowedDomains == ["example.com"])
    #expect(result.partnerSkippedDomains == ["www.example.com"])
    #expect(result.mutations.isEmpty)
    #expect(fixture.unblocks.unblockHostnameCallCount == 0)
  }

  @Test func anotherClientsAllowDoesNotSkipUnblocking() async throws {
    let fixture = makeWorkflow()
    let first = try #require(fixture.servers.servers.first?.id)
    let otherClientEntry = DomainQueryEntry(
      domain: "example.com",
      timestamp: now.addingTimeInterval(-10),
      queryType: "A",
      clientIP: "192.168.1.99",
      handling: .permitted,
      status: "CACHE",
      reply: "IP")
    fixture.history.getDomainQueryHistoryStub["example.com"]?[first] = .success(
      DomainQueryHistory(entries: [otherClientEntry], isComplete: true))

    let result = await fixture.workflow.unblock(domain: "example.com", duration: 60)

    #expect(result.allowedDomains.isEmpty)
    #expect(result.outcome == .processed)
    #expect(fixture.unblocks.unblockHostnameCallCount == 2)
  }

  @Test func latestPermittedEntrySupersedesOlderBlock() async throws {
    let fixture = makeWorkflow()
    for domain in ["example.com", "www.example.com"] {
      let older = history(.ruleBlocked, domain: domain).entries
      let latest = DomainQueryEntry(
        domain: domain,
        timestamp: now.addingTimeInterval(-1),
        queryType: "A",
        clientIP: clientIP,
        handling: .permitted,
        status: "FORWARDED",
        reply: nil)
      for id in fixture.servers.servers.map(\.id) {
        fixture.history.getDomainQueryHistoryStub[domain]?[id] = .success(
          DomainQueryHistory(entries: older + [latest], isComplete: true))
      }
    }

    let result = await fixture.workflow.unblock(domain: "example.com", duration: 60)
    #expect(result.outcome == .notBlocked)
    #expect(fixture.unblocks.unblockHostnameCallCount == 0)
  }

  @Test func failedHistoryDoesNotPreventNormalUnblocking() async throws {
    let fixture = makeWorkflow()
    let id = try #require(fixture.servers.servers.first?.id)
    fixture.history.getDomainQueryHistoryStub["example.com"]?[id] = .success(history(.ruleBlocked))
    fixture.history.getDomainQueryHistoryStub["www.example.com"]?[id] = .failure(.unauthorized)

    let result = await fixture.workflow.unblock(domain: "www.example.com", duration: 60)
    #expect(result.outcome == .processed)
    #expect(fixture.unblocks.unblockHostnameCallCount == 2)
    #expect(result.checks["www.example.com"]?[id] == .failure(.unauthorized))
  }

  @Test func partialWritesPreserveEveryServerResult() async throws {
    let fixture = makeWorkflow()
    let first = try #require(fixture.servers.servers.first?.id)
    let second = try #require(fixture.servers.servers.last?.id)
    fixture.history.getDomainQueryHistoryStub["example.com"]?[first] = .success(history(.ruleBlocked))
    fixture.unblocks.unblockHostnameHandler = { hostname, _ in
      hostname == "example.com"
        ? [first: .success(.added), second: .failure(.network("offline"))]
        : [first: .success(.alreadyPresent(enabled: true)), second: .success(.alreadyPresent(enabled: true))]
    }

    let result = await fixture.workflow.unblock(domain: "example.com", duration: 60)
    #expect(result.outcome == .processed)
    #expect(try result.mutations["example.com"]?[first]?.get() == .added)
    #expect(result.mutations["example.com"]?[second] == .failure(.network("offline")))
  }

  @Test(arguments: [DomainUnblockOutcome.renewed, .promoted, .alreadyPresent(enabled: false)])
  func existingRowsAreProcessedWithoutBlockEvidence(outcome: DomainUnblockOutcome) async throws {
    let fixture = makeWorkflow()
    let id = try #require(fixture.servers.servers.first?.id)
    fixture.unblocks.unblockHostnameStub[id] = .success(outcome)

    let result = await fixture.workflow.unblock(domain: "example.com", duration: outcome == .promoted ? nil : 60)
    #expect(result.outcome == .processed)
    #expect(fixture.unblocks.unblockHostnameCallCount == 2)
    #expect(try result.mutations["example.com"]?[id]?.get() == outcome)
  }

  @Test func errorsAndIncompleteEvidenceStillUnblockNormally() async throws {
    let fixture = makeWorkflow()
    let id = try #require(fixture.servers.servers.first?.id)
    fixture.history.getDomainQueryHistoryStub["example.com"]?[id] = .success(history(.upstreamBlocked))
    fixture.history.getDomainQueryHistoryStub["www.example.com"]?[id] = .success(
      DomainQueryHistory(entries: [], isComplete: false))
    #expect(await fixture.workflow.unblock(domain: "example.com", duration: 60).outcome == .processed)

    fixture.history.getDomainQueryHistoryStub["www.example.com"]?[id] = .failure(.unauthorized)
    let failed = await fixture.workflow.unblock(domain: "example.com", duration: 60)
    #expect(failed.outcome == .processed)
    #expect(failed.checks["www.example.com"]?[id] == .failure(.unauthorized))
  }

  @Test func failedWritesWithoutRealOutcomeAreUnavailable() async throws {
    let fixture = makeWorkflow()
    let id = try #require(fixture.servers.servers.first?.id)
    fixture.history.getDomainQueryHistoryStub["example.com"]?[id] = .success(history(.ruleBlocked))
    for server in fixture.servers.servers {
      fixture.unblocks.unblockHostnameStub[server.id] = .failure(.network("write failed"))
    }
    let result = await fixture.workflow.unblock(domain: "example.com", duration: 60)
    #expect(result.outcome == .unavailable)
    #expect(result.mutations["example.com"]?[id] == .failure(.network("write failed")))
  }

  @Test func missingReadResultsUnblockNormally() async {
    let fixture = makeWorkflow()
    fixture.history.getDomainQueryHistoryStub = [:]
    #expect(await fixture.workflow.unblock(domain: "example.com", duration: 60).outcome == .processed)
    #expect(fixture.unblocks.unblockHostnameCallCount == 2)
  }

  @Test func missingClientIPSkipsReadAndUnblocksNormally() async {
    let fixture = makeWorkflow()
    fixture.resolver.stubbedIP = nil
    let result = await fixture.workflow.unblock(domain: "example.com", duration: 60)
    #expect(result.outcome == .processed)
    #expect(fixture.history.getDomainQueryHistoryCallCount == 0)
    #expect(fixture.unblocks.unblockHostnameCallCount == 2)
    #expect(result.checks.isEmpty)
  }

  @Test func invalidHostnameAndNoServersMakeNoRequests() async {
    let fixture = makeWorkflow()
    let invalid = await fixture.workflow.unblock(domain: "example.com/path", duration: 60)
    #expect(invalid.outcome == .failed(.invalidDomain("example.com/path")))
    #expect(invalid.checks.isEmpty && invalid.mutations.isEmpty)
    fixture.servers.servers = []
    #expect(await fixture.workflow.unblock(domain: "example.com", duration: 60).outcome == .noServers)
    #expect(fixture.history.getDomainQueryHistoryCallCount == 0)
    #expect(fixture.unblocks.unblockHostnameCallCount == 0)
  }

  @Test func clientScopeStaysCapturedAndEachMutationUsesCurrentServers() async throws {
    let fixture = makeWorkflow()
    let originalIDs = Set(fixture.servers.servers.map(\.id))
    for domain in ["example.com", "www.example.com"] {
      for id in originalIDs {
        fixture.history.getDomainQueryHistoryStub[domain]?[id] = .success(history(.ruleBlocked, domain: domain))
      }
    }
    let removed = try #require(fixture.servers.servers.first?.id)
    fixture.servers.servers[0].label = "Captured server"
    let histories = fixture.history.getDomainQueryHistoryStub
    var resume: CheckedContinuation<Void, Never>?
    fixture.history.getDomainQueryHistoryHandler = { _, _, _ in
      await withCheckedContinuation { resume = $0 }
      return histories
    }
    let task = Task { await fixture.workflow.unblock(domain: "example.com", duration: 60) }
    await waitUntil { resume != nil }
    fixture.resolver.stubbedIP = "192.168.1.99"
    fixture.servers.servers.removeAll { $0.id == removed }
    let added = ServerConfig(label: "New", url: "http://new.local", version: .v6)
    fixture.servers.servers.append(added)
    fixture.unblocks.unblockHostnameStub = [added.id: .failure(.network("New server offline"))]
    resume?.resume()

    let result = await task.value
    #expect(result.clientIP == clientIP)
    #expect(result.serverLabels[removed] == "Captured server")
    #expect(result.serverLabels[added.id] == "New")
    #expect(fixture.history.getDomainQueryHistoryLastArgs?.forClientIP == clientIP)
    #expect(fixture.history.getDomainQueryHistoryLastArgs?.domains == result.candidateDomains)
    #expect(result.allowedDomains.isEmpty)
    #expect(result.mutations["example.com"]?[removed] == nil)
    #expect(result.mutations["example.com"]?[added.id] == .failure(.network("New server offline")))
  }

  @Test func apexAndWWWTriggersShareGuardThroughReadAndWrites() async {
    let fixture = makeWorkflow()
    let histories = fixture.history.getDomainQueryHistoryStub
    var readResume: CheckedContinuation<Void, Never>?
    fixture.history.getDomainQueryHistoryHandler = { _, _, _ in
      await withCheckedContinuation { readResume = $0 }
      return histories
    }
    var writeResume: CheckedContinuation<Void, Never>?
    let ids = Set(fixture.servers.servers.map(\.id))
    fixture.unblocks.unblockHostnameHandler = { hostname, _ in
      if hostname == "example.com" { await withCheckedContinuation { writeResume = $0 } }
      return Dictionary(uniqueKeysWithValues: ids.map { ($0, .success(.alreadyPresent(enabled: true))) })
    }
    let first = Task { await fixture.workflow.unblock(domain: "www.example.com", duration: 60) }
    await waitUntil { readResume != nil }
    fixture.resolver.stubbedIP = nil
    #expect(await fixture.workflow.unblock(domain: "EXAMPLE.COM.", duration: 60).outcome == .inProgress)
    fixture.resolver.stubbedIP = clientIP
    #expect(fixture.history.getDomainQueryHistoryCallCount == 1)
    readResume?.resume()
    await waitUntil { writeResume != nil }
    #expect(await fixture.workflow.unblock(domain: "example.com", duration: nil).outcome == .inProgress)
    #expect(fixture.unblocks.unblockHostnameCallCount == 1)
    writeResume?.resume()
    #expect(await first.value.outcome == .processed)

    fixture.history.getDomainQueryHistoryHandler = nil
    fixture.unblocks.unblockHostnameHandler = nil
    #expect(await fixture.workflow.unblock(domain: "example.com", duration: 60).outcome == .processed)
    #expect(fixture.history.getDomainQueryHistoryCallCount == 2)
  }

  @Test func cancellationAfterReadPreventsAnyWrite() async throws {
    let fixture = makeWorkflow()
    let id = try #require(fixture.servers.servers.first?.id)
    fixture.history.getDomainQueryHistoryStub["example.com"]?[id] = .success(history(.ruleBlocked))
    let histories = fixture.history.getDomainQueryHistoryStub
    var resume: CheckedContinuation<Void, Never>?
    fixture.history.getDomainQueryHistoryHandler = { _, _, _ in
      await withCheckedContinuation { resume = $0 }
      return histories
    }
    let task = Task { await fixture.workflow.unblock(domain: "example.com", duration: 60) }
    await waitUntil { resume != nil }
    task.cancel()
    resume?.resume()
    let result = await task.value
    #expect(result.outcome == .cancelled)
    #expect(fixture.unblocks.unblockHostnameCallCount == 0)
    #expect(try result.checks["example.com"]?[id]?.get() == .ruleBlocked)
    #expect(result.mutations.isEmpty)
  }

  @Test func cancellationBeforeStartPreventsHistoryReads() async {
    let fixture = makeWorkflow()
    let task = Task { await fixture.workflow.unblock(domain: "example.com", duration: 60) }
    task.cancel()
    #expect(await task.value.outcome == .cancelled)
    #expect(fixture.history.getDomainQueryHistoryCallCount == 0)
    #expect(fixture.unblocks.unblockHostnameCallCount == 0)
  }

  @Test func cancellationAfterCompletedWriteKeepsOutcomeAndStopsNextCandidate() async throws {
    let fixture = makeWorkflow()
    let id = try #require(fixture.servers.servers.first?.id)
    var resume: CheckedContinuation<Void, Never>?
    fixture.unblocks.unblockHostnameHandler = { _, _ in
      await withCheckedContinuation { resume = $0 }
      return [id: .success(.renewed)]
    }
    let task = Task { await fixture.workflow.unblock(domain: "example.com", duration: 60) }
    await waitUntil { resume != nil }
    task.cancel()
    resume?.resume()
    let result = await task.value
    #expect(result.outcome == .processed)
    #expect(try result.mutations["example.com"]?[id]?.get() == .renewed)
    #expect(result.mutations["www.example.com"] == nil)
    #expect(fixture.unblocks.unblockHostnameCallCount == 1)
  }

  @Test func inProgressDoesNotCountAsRealRowOutcome() async {
    let fixture = makeWorkflow()
    for server in fixture.servers.servers {
      fixture.unblocks.unblockHostnameStub[server.id] = .success(.inProgress)
    }
    #expect(await fixture.workflow.unblock(domain: "example.com", duration: 60).outcome != .processed)
  }

  @Test func unblockAnywayWritesWithoutHistoryRead() async {
    let fixture = makeWorkflow()

    let result = await fixture.workflow.unblockAnyway(
      hostnames: ["example.com", "www.example.com"], requestedDomain: "example.com", duration: 1800)

    #expect(fixture.history.getDomainQueryHistoryCallCount == 0)
    #expect(fixture.unblocks.ownsTemporaryUnblockCallCount == 0)
    #expect(
      fixture.unblocks.unblockHostnameCalls == [
        UnblockHostnameCall(hostname: "example.com", duration: 1800),
        UnblockHostnameCall(hostname: "www.example.com", duration: 1800)
      ])
    #expect(result.duration == 1800)
    #expect(result.allowedDomains.isEmpty)
    #expect(result.outcome == .processed)
  }

  @Test func unblockAnywayInFlightReturnsInProgress() async {
    let fixture = makeWorkflow()
    let histories = fixture.history.getDomainQueryHistoryStub
    var readResume: CheckedContinuation<Void, Never>?
    fixture.history.getDomainQueryHistoryHandler = { _, _, _ in
      await withCheckedContinuation { readResume = $0 }
      return histories
    }
    let first = Task { await fixture.workflow.unblock(domain: "example.com", duration: 60) }
    await waitUntil { readResume != nil }

    let blocked = await fixture.workflow.unblockAnyway(
      hostnames: ["example.com", "www.example.com"], requestedDomain: "www.example.com", duration: 60)

    #expect(blocked.outcome == .inProgress)
    #expect(fixture.unblocks.unblockHostnameCallCount == 0)
    readResume?.resume()
    _ = await first.value
  }

  @Test func resultCarriesDuration() async {
    let fixture = makeWorkflow()
    #expect(await fixture.workflow.unblock(domain: "example.com", duration: nil).duration == nil)
    #expect(await fixture.workflow.unblock(domain: "example.com", duration: 600).duration == 600)
  }

  private struct WorkflowFixture {
    let servers: MockServerOperator
    let history: MockDomainQueryHistoryReader
    let unblocks: MockDomainUnblocking
    let resolver: MockLocalIPAddressResolver
    let workflow: LiveBrowserDomainUnblocker
  }

  private func makeWorkflow() -> WorkflowFixture {
    let servers = MockServerOperator()
    servers.servers = [
      ServerConfig(label: "Primary", url: "http://primary.local", version: .v6),
      ServerConfig(label: "Secondary", url: "http://secondary.local", version: .v5)
    ]
    let history = MockDomainQueryHistoryReader()
    for domain in ["example.com", "www.example.com"] {
      history.getDomainQueryHistoryStub[domain] = Dictionary(
        uniqueKeysWithValues: servers.servers.map {
          ($0.id, .success(DomainQueryHistory(entries: [], isComplete: true)))
        })
    }
    let unblocks = MockDomainUnblocking()
    unblocks.unblockHostnameStub = Dictionary(
      uniqueKeysWithValues: servers.servers.map { ($0.id, .success(.added)) })
    let resolver = MockLocalIPAddressResolver()
    resolver.stubbedIP = clientIP
    let workflow = LiveBrowserDomainUnblocker(
      servers: servers,
      history: history,
      unblocks: unblocks,
      networkInterface: resolver,
      now: { now })
    return WorkflowFixture(
      servers: servers, history: history, unblocks: unblocks, resolver: resolver, workflow: workflow)
  }

  private func history(_ handling: DomainQueryHandling, domain: String = "example.com") -> DomainQueryHistory {
    DomainQueryHistory(
      entries: [
        DomainQueryEntry(
          domain: domain,
          timestamp: now.addingTimeInterval(-10),
          queryType: "A",
          clientIP: clientIP,
          handling: handling,
          status: String(describing: handling),
          reply: nil)
      ], isComplete: true)
  }
}

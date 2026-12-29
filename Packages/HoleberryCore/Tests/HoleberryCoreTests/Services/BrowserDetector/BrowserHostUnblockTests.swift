import Foundation
import HoleberryCoreTestSupport
import Testing

@testable import HoleberryCore

@MainActor
@Suite("Browser host unblock")
struct BrowserHostUnblockTests {
  private let primaryServer = UUID(uuidString: "11111111-1111-1111-1111-111111111111")!
  private let secondaryServer = UUID(uuidString: "22222222-2222-2222-2222-222222222222")!

  @Test("A www host unblocks both spellings")
  func wwwHostUnblocksBothSpellings() async {
    let unblocker = MockDomainUnblocking()

    let result = await unblocker.unblock(browserHost: "www.example.com", duration: 300)

    #expect(result.requestedHost == "www.example.com")
    #expect(result.candidates == ["example.com", "www.example.com"])
    #expect(
      unblocker.unblockCalls == [
        UnblockCall(domain: "example.com", duration: 300, scope: .all),
        UnblockCall(domain: "www.example.com", duration: 300, scope: .all)
      ])
  }

  @Test("A permanent www host unblock writes both spellings")
  func permanentWWWHostUnblocksBothSpellings() async {
    let unblocker = MockDomainUnblocking()

    let result = await unblocker.unblock(browserHost: "www.example.com", duration: nil)

    #expect(result.requestedHost == "www.example.com")
    #expect(
      unblocker.unblockCalls == [
        UnblockCall(domain: "example.com", duration: nil, scope: .all),
        UnblockCall(domain: "www.example.com", duration: nil, scope: .all)
      ])
  }

  @Test("An apex host unblocks both spellings")
  func apexHostUnblocksBothSpellings() async {
    let unblocker = MockDomainUnblocking()

    let result = await unblocker.unblock(browserHost: "example.com", duration: 60)

    #expect(result.requestedHost == "example.com")
    #expect(result.candidates == ["example.com", "www.example.com"])
    #expect(
      unblocker.unblockCalls == [
        UnblockCall(domain: "example.com", duration: 60, scope: .all),
        UnblockCall(domain: "www.example.com", duration: 60, scope: .all)
      ])
  }

  @Test("An IPv4 host unblocks once")
  func ipv4HostUnblocksOnce() async {
    let unblocker = MockDomainUnblocking()

    let result = await unblocker.unblock(browserHost: "192.168.1.2", duration: 300)

    #expect(result.candidates == ["192.168.1.2"])
    #expect(unblocker.unblockCalls == [UnblockCall(domain: "192.168.1.2", duration: 300, scope: .all)])
  }

  @Test("An invalid host keeps one exact write and its result")
  func invalidHostKeepsOneExactWrite() async {
    let unblocker = MockDomainUnblocking()
    unblocker.unblockStub = [primaryServer: .success(.added)]

    let result = await unblocker.unblock(browserHost: "example.com:80", duration: 300)

    #expect(unblocker.unblockCalls == [UnblockCall(domain: "example.com:80", duration: 300, scope: .all)])
    #expect(result.candidates == ["example.com:80"])
    #expect(result.results["example.com:80"] == unblocker.unblockStub)
  }

  @Test("Each spelling keeps its own results")
  func eachSpellingKeepsItsOwnResults() async {
    let primary = primaryServer
    let unblocker = MockDomainUnblocking()
    unblocker.unblockHandler = { domain, _ in
      if domain == "example.com" {
        return [primary: .success(.added)]
      }
      return [primary: .success(.alreadyPresent(enabled: false))]
    }

    let result = await unblocker.unblock(browserHost: "www.example.com", duration: 300)

    #expect(
      result.results == [
        "example.com": [primary: .success(.added)],
        "www.example.com": [primary: .success(.alreadyPresent(enabled: false))]
      ])
  }

  @Test("A failure names the spelling no server accepted")
  func failureNamesFailedSpelling() {
    let result = makeResult(results: [
      "example.com": [primaryServer: .success(.added)],
      "www.example.com": [primaryServer: .failure(.unauthorized)]
    ])

    let failure = result.failure(failureOrder: [primaryServer])

    #expect(failure?.domains == ["www.example.com"])
    #expect(failure?.message == ServerError.unauthorized.localizedDescription)
  }

  @Test("Both failed spellings are named with the first error")
  func bothFailedSpellingsAreNamed() {
    let first = ServerError.network("first")
    let second = ServerError.network("second")
    let result = makeResult(results: [
      "example.com": [primaryServer: .failure(first)],
      "www.example.com": [primaryServer: .failure(second)]
    ])

    let failure = result.failure(failureOrder: [primaryServer])

    #expect(failure?.domains == ["example.com", "www.example.com"])
    #expect(failure?.message == first.localizedDescription)
  }

  @Test("A spelling one server accepted is not a failure")
  func spellingAcceptedByOneServerIsNotFailure() {
    let result = makeResult(results: [
      "example.com": [primaryServer: .failure(.unauthorized), secondaryServer: .success(.added)],
      "www.example.com": [secondaryServer: .success(.added)]
    ])

    #expect(result.failure(failureOrder: [primaryServer, secondaryServer]) == nil)
  }

  @Test("No configured server fails every spelling")
  func noConfiguredServerFailsEverySpelling() {
    let result = makeResult(results: ["example.com": [:], "www.example.com": [:]])

    let failure = result.failure(failureOrder: [])

    #expect(failure?.domains == ["example.com", "www.example.com"])
    #expect(failure?.message == ServerError.unknown("No configured Pi-hole server").localizedDescription)
  }

  @Test("All spellings accepted produce no failure")
  func allSpellingsAcceptedProduceNoFailure() {
    let result = makeResult(results: [
      "example.com": [primaryServer: .success(.added)],
      "www.example.com": [primaryServer: .success(.alreadyPresent(enabled: true))]
    ])

    #expect(result.failure(failureOrder: [primaryServer]) == nil)
  }

  @Test("Both spellings already present names the requested host")
  func bothSpellingsPresentNamesRequestedHost() {
    let result = makeResult(results: [
      "example.com": [primaryServer: .success(.alreadyPresent(enabled: true))],
      "www.example.com": [primaryServer: .success(.alreadyPresent(enabled: true))]
    ])

    #expect(
      result.alreadyAllowlistedNotices
        == ["www.example.com": [primaryServer: .alreadyPresent(enabled: true)]])
  }

  @Test("A spelling that was not already present suppresses the notice")
  func mixedWritesSuppressNotice() {
    let present = DomainUnblockOutcome.alreadyPresent(enabled: true)
    let added = makeResult(results: [
      "example.com": [primaryServer: .success(present)],
      "www.example.com": [primaryServer: .success(.added)]
    ])
    let failed = makeResult(results: [
      "example.com": [primaryServer: .success(present)],
      "www.example.com": [primaryServer: .failure(.unauthorized)]
    ])

    #expect(added.alreadyAllowlistedNotices.isEmpty)
    #expect(failed.alreadyAllowlistedNotices.isEmpty)
  }

  @Test("A disabled www spelling warns without a requested-host notice")
  func disabledSpellingWarns() {
    let result = makeResult(results: [
      "example.com": [primaryServer: .success(.alreadyPresent(enabled: true))],
      "www.example.com": [primaryServer: .success(.alreadyPresent(enabled: false))]
    ])

    #expect(
      result.alreadyAllowlistedNotices
        == ["www.example.com": [primaryServer: .alreadyPresent(enabled: false)]])
  }

  @Test(
    "A disabled spelling warns whatever its sibling did",
    arguments: [
      Result<DomainUnblockOutcome, ServerError>?.some(.success(.added)),
      .some(.success(.renewed)),
      .some(.success(.promoted)),
      .some(.success(.inProgress)),
      .some(.failure(.unauthorized)),
      .none
    ])
  func disabledSpellingWarnsWhateverSiblingDid(
    sibling: Result<DomainUnblockOutcome, ServerError>?
  ) {
    var results: [String: [UUID: Result<DomainUnblockOutcome, ServerError>]] = [
      "example.com": [primaryServer: .success(.alreadyPresent(enabled: false))]
    ]
    results["www.example.com"] = sibling.map { [primaryServer: $0] }

    let result = makeResult(results: results)

    #expect(
      result.alreadyAllowlistedNotices
        == ["example.com": [primaryServer: .alreadyPresent(enabled: false)]])
  }

  @Test("Both disabled spellings each get a warning")
  func bothDisabledSpellingsEachWarn() {
    let result = makeResult(results: [
      "example.com": [primaryServer: .success(.alreadyPresent(enabled: false))],
      "www.example.com": [primaryServer: .success(.alreadyPresent(enabled: false))]
    ])

    #expect(
      result.alreadyAllowlistedNotices
        == [
          "example.com": [primaryServer: .alreadyPresent(enabled: false)],
          "www.example.com": [primaryServer: .alreadyPresent(enabled: false)]
        ])
  }

  @Test("An unknown enabled state names the requested host")
  func unknownEnabledStateNamesRequestedHost() {
    let result = makeResult(results: [
      "example.com": [primaryServer: .success(.alreadyPresent(enabled: true))],
      "www.example.com": [primaryServer: .success(.alreadyPresent(enabled: nil))]
    ])

    #expect(
      result.alreadyAllowlistedNotices
        == ["www.example.com": [primaryServer: .alreadyPresent(enabled: nil)]])
  }

  @Test("Only servers with every spelling present are named")
  func onlyServersWithEverySpellingPresentAreNamed() {
    let result = makeResult(results: [
      "example.com": [
        primaryServer: .success(.alreadyPresent(enabled: true)),
        secondaryServer: .success(.added)
      ],
      "www.example.com": [
        primaryServer: .success(.alreadyPresent(enabled: true)),
        secondaryServer: .success(.added)
      ]
    ])

    #expect(
      result.alreadyAllowlistedNotices
        == ["www.example.com": [primaryServer: .alreadyPresent(enabled: true)]])
  }

  @Test("A server missing a spelling is not named")
  func serverMissingSpellingIsNotNamed() {
    let result = makeResult(results: [
      "example.com": [
        primaryServer: .success(.alreadyPresent(enabled: true)),
        secondaryServer: .success(.alreadyPresent(enabled: true))
      ],
      "www.example.com": [primaryServer: .success(.alreadyPresent(enabled: true))]
    ])

    #expect(
      result.alreadyAllowlistedNotices
        == ["www.example.com": [primaryServer: .alreadyPresent(enabled: true)]])
  }

  private func makeResult(
    results: [String: [UUID: Result<DomainUnblockOutcome, ServerError>]]
  ) -> BrowserHostUnblockResult {
    BrowserHostUnblockResult(
      requestedHost: "www.example.com",
      candidates: ["example.com", "www.example.com"],
      results: results)
  }
}

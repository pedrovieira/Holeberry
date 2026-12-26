import Foundation
import Testing

@testable import HoleberryCore

@Suite("PiholeDomainUnblockPolicy")
struct PiholeDomainUnblockPolicyTests {
  private func record(uuid: String = "record-uuid") -> TempUnblockRecord {
    TempUnblockRecord(domain: "example.com", uuid: uuid, startDateUTC: Date(), durationSeconds: 300)
  }

  private func entry(comment: String?, enabled: Bool? = true) -> DomainEntry {
    DomainEntry(id: 1, domain: "example.com", type: 0, comment: comment, enabled: enabled)
  }

  private func isAlreadyGone(_ outcome: RemovalOutcome) -> Bool {
    if case .alreadyGone = outcome { return true }
    return false
  }

  private func isRetry(_ outcome: RemovalOutcome) -> Bool {
    if case .retry = outcome { return true }
    return false
  }

  @Test("Domain identity matches the shared normalizer", arguments: [PiholeVersion.v5, .v6])
  func identityMatchesSharedNormalizer(version: PiholeVersion) throws {
    let policy = ConcreteDomainUnblockPolicyFactory().makePolicy(for: .pihole(version))

    #expect(policy.identity(for: "Example.COM") == "example.com")
    #expect(policy.identity(for: "Example.COM") == PiholeDomain.identity("Example.COM"))
    #expect(try policy.validatedIdentity(for: "Example.COM") == "example.com")
    #expect(throws: ServerError.invalidDomain("a..b")) {
      try policy.validatedIdentity(for: "a..b")
    }
    #expect(throws: ServerError.invalidDomain("")) {
      try policy.validatedIdentity(for: "")
    }
  }

  @Test("Tokens and comments carry the holeberryapp marker", arguments: [PiholeVersion.v5, .v6])
  func tokenAndComment(version: PiholeVersion) {
    let policy = ConcreteDomainUnblockPolicyFactory().makePolicy(for: .pihole(version))
    let token = policy.makeToken()

    #expect(token.hasPrefix("via holeberryapp.com / "))
    let identifier = String(token.dropFirst("via holeberryapp.com / ".count))
    #expect(UUID(uuidString: identifier) != nil)
    #expect(policy.makeToken() != token)
    #expect(policy.comment(forToken: nil) == "via holeberryapp.com")
    #expect(policy.comment(forToken: token) == token)
  }

  @Test("v5 trusts the local record and v6 requires the comment token")
  func ownership() {
    let v5 = PiholeV5DomainUnblockPolicy()
    let v6 = PiholeV6DomainUnblockPolicy()
    let saved = record()

    #expect(v5.isOwned(entry(comment: "someone-else"), by: saved))
    #expect(!v6.isOwned(entry(comment: "someone-else"), by: saved))
    #expect(v6.isOwned(entry(comment: saved.uuid), by: saved))
  }

  @Test("Existing entries classify as recovery, renewal, promotion, or unrelated")
  func classifyExisting() {
    let v5 = PiholeV5DomainUnblockPolicy()
    let v6 = PiholeV6DomainUnblockPolicy()
    let saved = record()
    let token = "request-token"

    #expect(v6.classifyExisting(entry(comment: token), token: token, record: nil, temporary: true) == .recover)
    #expect(v5.classifyExisting(entry(comment: "someone-else"), token: token, record: saved, temporary: true) == .renew)
    #expect(
      v6.classifyExisting(entry(comment: saved.uuid), token: token, record: saved, temporary: true) == .renew)
    #expect(
      v6.classifyExisting(entry(comment: saved.uuid), token: token, record: saved, temporary: false) == .promote)
    #expect(
      v6.classifyExisting(entry(comment: "someone-else"), token: token, record: nil, temporary: true)
        == .alreadyPresent(enabled: true))
    #expect(
      v6.classifyExisting(entry(comment: "someone-else"), token: token, record: saved, temporary: true)
        == .alreadyPresent(enabled: true))
  }

  @Test("Lost-response adoption follows the version's insert rules", arguments: [PiholeVersion.v5, .v6])
  func lostResponseAdoption(version: PiholeVersion) {
    let policy = ConcreteDomainUnblockPolicyFactory().makePolicy(for: .pihole(version))
    let token = "request-token"
    let foreign = entry(comment: "someone-else")
    let adoptedOnV6 = version == .v6

    #expect(
      policy.shouldAdoptAfterFailedAdd(
        error: ServerError.server(500, "boom"), existing: entry(comment: token), token: token, temporary: true))
    #expect(
      !policy.shouldAdoptAfterFailedAdd(
        error: ServerError.unknown("boom"), existing: entry(comment: token), token: token, temporary: false))
    #expect(
      policy.shouldAdoptAfterFailedAdd(
        error: ServerError.server(400, "bad"), existing: foreign, token: token, temporary: true) == adoptedOnV6)
    #expect(
      policy.shouldAdoptAfterFailedAdd(
        error: ServerError.server(201, "created"), existing: foreign, token: token, temporary: true) == adoptedOnV6)
    #expect(
      policy.shouldAdoptAfterFailedAdd(
        error: ServerError.decoding("bad json"), existing: foreign, token: token, temporary: true) == adoptedOnV6)
    #expect(
      !policy.shouldAdoptAfterFailedAdd(
        error: ServerError.server(500, "boom"), existing: foreign, token: token, temporary: true))
  }

  @Test("The factory picks the policy for the server version")
  func factoryPicksPolicyPerVersion() {
    let factory = ConcreteDomainUnblockPolicyFactory()

    #expect(factory.makePolicy(for: .pihole(.v5)) is PiholeV5DomainUnblockPolicy)
    #expect(factory.makePolicy(for: .pihole(.v6)) is PiholeV6DomainUnblockPolicy)
  }

  @Test("Removal errors map to already gone or retry", arguments: [PiholeVersion.v5, .v6])
  func removalOutcome(version: PiholeVersion) {
    let policy = ConcreteDomainUnblockPolicyFactory().makePolicy(for: .pihole(version))

    #expect(isAlreadyGone(policy.removalOutcome(for: ServerError.unknown("gone"))))
    #expect(isAlreadyGone(policy.removalOutcome(for: ServerError.invalidDomain("x"))))
    #expect(isAlreadyGone(policy.removalOutcome(for: ServerError.server(404, "missing"))))
    #expect(isRetry(policy.removalOutcome(for: ServerError.server(500, "boom"))))
    #expect(isRetry(policy.removalOutcome(for: URLError(.timedOut))))
  }
}

import Foundation
import HoleberryCore
import Testing

// Inventory rows 23-28 and 31-33: gravity aggregation and domain no-op fan-out.
@Suite("Notification outcome aggregation")
@MainActor
struct NotificationOutcomeAggregationTests {
  private let home = UUID()
  private let office = UUID()

  private func isGravityCompleted(_ kind: UserNotificationKind?) -> Bool {
    if case .gravityUpdateCompleted? = kind { return true }
    return false
  }

  private func isGravityFailedAll(_ kind: UserNotificationKind?) -> Bool {
    if case .gravityUpdateFailedAll? = kind { return true }
    return false
  }

  private func partialFailure(_ kind: UserNotificationKind?) -> (serverName: String, category: String)? {
    guard case .gravityUpdatePartiallyCompleted(let failure)? = kind else { return nil }
    return failure
  }

  @Test("no outcomes post nothing")
  func emptyOutcomes() {
    let kind = UserNotificationKind.gravityOutcome([:]) { _ in nil }
    #expect(kind == nil)
  }

  @Test("all successes complete")
  func allSucceeded() {
    let one = UserNotificationKind.gravityOutcome([home: .succeeded]) { _ in "Home" }
    #expect(isGravityCompleted(one))
    let two = UserNotificationKind.gravityOutcome([home: .succeeded, office: .succeeded]) {
      $0 == self.home ? "Home" : "Office"
    }
    #expect(isGravityCompleted(two))
  }

  @Test("no success at all fails every server")
  func noSuccess() {
    let failed = UserNotificationKind.gravityOutcome([home: .failed(.network("x"))]) { _ in nil }
    #expect(isGravityFailedAll(failed))
    let noChange = UserNotificationKind.gravityOutcome([home: .noChange]) { _ in nil }
    #expect(isGravityFailedAll(noChange))
    let mixed = UserNotificationKind.gravityOutcome([home: .failed(.network("x")), office: .noChange]) { _ in nil }
    #expect(isGravityFailedAll(mixed))
  }

  @Test("partial run names the failed server and category")
  func partialNetworkFailure() {
    let kind = UserNotificationKind.gravityOutcome([home: .succeeded, office: .failed(.network("x"))]) {
      $0 == self.office ? "Office" : "Home"
    }
    let failure = partialFailure(kind)
    #expect(failure?.serverName == "Office")
    #expect(failure?.category == "network")
  }

  @Test("partial run with no change")
  func partialNoChange() {
    let kind = UserNotificationKind.gravityOutcome([home: .succeeded, office: .noChange]) {
      $0 == self.home ? "Home" : "Office"
    }
    let failure = partialFailure(kind)
    #expect(failure?.serverName == "Office")
    #expect(failure?.category == "no change detected")
  }

  @Test("partial run falls back to Pi-hole when the label is missing")
  func partialWithoutLabel() {
    let kind = UserNotificationKind.gravityOutcome([home: .succeeded, office: .failed(.network("x"))]) { _ in nil }
    #expect(partialFailure(kind)?.serverName == "Pi-hole")
  }

  private func noOpSummary(_ kinds: [UserNotificationKind]) -> Set<String> {
    Set(
      kinds.compactMap { kind in
        guard case .domainAlreadyAllowlisted(let domain, let serverName, let enabled) = kind else {
          return nil
        }
        return "\(domain)|\(serverName)|\(enabled.map(String.init) ?? "nil")"
      }
    )
  }

  @Test("non no-op outcomes fan out to nothing")
  func noOpIgnoresOtherOutcomes() {
    let outcomes: [UUID: DomainUnblockOutcome] = [
      home: .added,
      office: .inProgress,
      UUID(): .renewed,
      UUID(): .promoted
    ]
    let kinds = UserNotificationKind.domainNoOps(outcomes, domain: "ads.example") { _ in "Home" }
    #expect(kinds.isEmpty)
  }

  @Test("each already-present server gets its own notification")
  func noOpPerServer() {
    let outcomes: [UUID: DomainUnblockOutcome] = [
      home: .alreadyPresent(enabled: true),
      office: .alreadyPresent(enabled: false)
    ]
    let kinds = UserNotificationKind.domainNoOps(outcomes, domain: "ads.example") { id in
      id == self.home ? "Home" : "Office"
    }
    #expect(kinds.count == 2)
    #expect(noOpSummary(kinds) == ["ads.example|Home|true", "ads.example|Office|false"])
  }

  @Test("an unknown allowlist state survives aggregation and copy")
  func noOpKeepsUnknownEnabledState() {
    let kinds = UserNotificationKind.domainNoOps(
      [home: .alreadyPresent(enabled: nil)],
      domain: "ads.example"
    ) { _ in "Home" }

    #expect(kinds.count == 1)
    #expect(noOpSummary(kinds) == ["ads.example|Home|nil"])
    #expect(UserNotificationContent(kind: kinds[0]).body == "ads.example is already allowlisted on Home.")
  }

  @Test("missing label falls back to Pi-hole")
  func noOpWithoutLabel() {
    let kinds = UserNotificationKind.domainNoOps([home: .alreadyPresent(enabled: false)], domain: "ads.example") { _ in
      nil
    }
    #expect(kinds.count == 1)
    #expect(noOpSummary(kinds) == ["ads.example|Pi-hole|false"])
  }
}

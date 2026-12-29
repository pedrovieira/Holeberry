import AppKit
import HoleberryCore
import HoleberryCoreTestSupport
import Testing

@MainActor
@Suite("Browser domain unblock presenter")
struct BrowserDomainUnblockPresenterTests {
  private func makeResult(
    outcome: BrowserDomainUnblockOutcome = .notBlocked,
    requestedDomain: String = "example.com",
    candidateDomains: [String] = [],
    allowedDomains: [String] = [],
    partnerSkippedDomains: [String] = [],
    mutations: [String: [UUID: Result<DomainUnblockOutcome, ServerError>]] = [:],
    serverLabels: [UUID: String] = [:]
  ) -> BrowserDomainUnblockResult {
    BrowserDomainUnblockResult(
      outcome: outcome,
      requestedDomain: requestedDomain,
      candidateDomains: candidateDomains,
      serverLabels: serverLabels,
      mutations: mutations,
      allowedDomains: allowedDomains,
      partnerSkippedDomains: partnerSkippedDomains
    )
  }

  @MainActor
  private final class AlertRecorder {
    let log: FakeEventLog
    var answer: Bool
    private(set) var requestedDomains: [[String]] = []

    init(log: FakeEventLog, answer: Bool) {
      self.log = log
      self.answer = answer
    }

    func confirm(_ domains: [String]) -> Bool {
      requestedDomains.append(domains)
      log.append("alert")
      return answer
    }
  }

  private struct Harness {
    let presenter: BrowserDomainUnblockPresenter
    let notifier: FakeBrowserUnblockNotifier
    let alert: AlertRecorder
  }

  private func makePresenter(
    unblocker: MockBrowserDomainUnblocking,
    log: FakeEventLog,
    alertAnswer: Bool,
    checkEnabled: Bool
  ) -> Harness {
    let notifier = FakeBrowserUnblockNotifier(log: log)
    let alert = AlertRecorder(log: log, answer: alertAnswer)
    let presenter = BrowserDomainUnblockPresenter(
      unblocker: unblocker,
      notifier: notifier,
      serverCatalog: MockServerOperator(),
      unblockConfirmation: alert.confirm
    ) {
      checkEnabled
    }
    return Harness(presenter: presenter, notifier: notifier, alert: alert)
  }

  @Test("Toggle off runs only the direct path")
  func toggleOffRunsDirectPathOnly() async {
    let unblocker = MockBrowserDomainUnblocking()
    let log = FakeEventLog()
    let harness = makePresenter(
      unblocker: unblocker, log: log, alertAnswer: true, checkEnabled: false)

    var directCalls = 0
    await harness.presenter.run(domain: "example.com", duration: 1800) {
      directCalls += 1
    }

    #expect(directCalls == 1)
    #expect(unblocker.tryUnblockCallCount == 0)
    #expect(unblocker.tryUnblockLastArgs == nil)
    #expect(harness.notifier.noOpCalls.isEmpty)
    #expect(harness.notifier.scheduledKinds.isEmpty)
    #expect(harness.alert.requestedDomains.isEmpty)
    #expect(log.entries.isEmpty)
  }

  @Test("The presenter passes the confirmation through and schedules no notifications for an ALLOW-only result")
  func allowOnlyAsksConfirmationWithoutNotifications() async {
    let unblocker = MockBrowserDomainUnblocking()
    unblocker.tryUnblockHandler = { domain, _, confirmation in
      #expect(await confirmation(["example.com", "www.example.com"]))
      return BrowserDomainUnblockResult(
        outcome: .notBlocked,
        requestedDomain: domain,
        candidateDomains: ["example.com", "www.example.com"],
        allowedDomains: ["example.com", "www.example.com"])
    }
    let log = FakeEventLog()
    let harness = makePresenter(
      unblocker: unblocker, log: log, alertAnswer: true, checkEnabled: true)

    await harness.presenter.run(domain: "example.com", duration: 1800) {}

    #expect(
      unblocker.tryUnblockLastArgs
        == BrowserUnblockCall(domain: "example.com", duration: 1800))
    #expect(log.entries == ["alert"])
    #expect(harness.alert.requestedDomains == [["example.com", "www.example.com"]])
    #expect(harness.notifier.noOpCalls.isEmpty)
    #expect(harness.notifier.scheduledKinds.isEmpty)
    #expect(unblocker.tryUnblockCallCount == 1)
  }

  @Test("A combined result schedules notifications and the presenter never calls the unblocker again")
  func combinedResultSchedulesNotificationsWithoutCallingAgain() async {
    let serverID = UUID()
    let unblocker = MockBrowserDomainUnblocking()
    unblocker.tryUnblockHandler = { domain, _, confirmation in
      #expect(await confirmation(["example.com"]))
      return BrowserDomainUnblockResult(
        outcome: .processed,
        requestedDomain: domain,
        candidateDomains: ["example.com", "www.example.com"],
        serverLabels: [serverID: "Server A"],
        mutations: ["example.com": [serverID: .success(.added)]])
    }
    let log = FakeEventLog()
    let harness = makePresenter(
      unblocker: unblocker, log: log, alertAnswer: true, checkEnabled: true)

    await harness.presenter.run(domain: "example.com", duration: 1800) {}

    #expect(unblocker.tryUnblockCallCount == 1)
    #expect(
      unblocker.tryUnblockLastArgs
        == BrowserUnblockCall(domain: "example.com", duration: 1800))
    #expect(harness.alert.requestedDomains == [["example.com"]])
    #expect(log.entries == ["alert", "noop:example.com"])
    #expect(harness.notifier.noOpCalls.count == 1)
    #expect(harness.notifier.noOpCalls.first?.domain == "example.com")
    #expect(harness.notifier.noOpCalls.first?.outcomes == [serverID: .added])
  }

  @Test("A partner-only skip shows no alert and schedules nothing")
  func partnerOnlySkipDoesNotAskForConfirmation() async {
    let unblocker = MockBrowserDomainUnblocking()
    unblocker.tryUnblockStub = makeResult(
      candidateDomains: ["example.com", "www.example.com"],
      partnerSkippedDomains: ["www.example.com"])
    let log = FakeEventLog()
    let harness = makePresenter(
      unblocker: unblocker, log: log, alertAnswer: true, checkEnabled: true)

    await harness.presenter.run(domain: "example.com", duration: 900) {}

    #expect(
      unblocker.tryUnblockLastArgs
        == BrowserUnblockCall(domain: "example.com", duration: 900))
    #expect(harness.alert.requestedDomains.isEmpty)
    #expect(harness.notifier.noOpCalls.isEmpty)
    #expect(harness.notifier.scheduledKinds.isEmpty)
  }

  @Test("A mixed result schedules the no-op notification after the alert")
  func mixedResultNotifiesAfterAlert() async {
    let serverID = UUID()
    let unblocker = MockBrowserDomainUnblocking()
    unblocker.tryUnblockHandler = { domain, _, confirmation in
      #expect(await confirmation(["example.com"]) == false)
      return BrowserDomainUnblockResult(
        outcome: .processed,
        requestedDomain: domain,
        candidateDomains: ["example.com", "www.example.com"],
        serverLabels: [serverID: "Server A"],
        mutations: ["www.example.com": [serverID: .success(.alreadyPresent(enabled: true))]],
        allowedDomains: ["example.com"])
    }
    let log = FakeEventLog()
    let harness = makePresenter(
      unblocker: unblocker, log: log, alertAnswer: false, checkEnabled: true)

    await harness.presenter.run(domain: "example.com", duration: 1800) {}

    #expect(log.entries == ["alert", "noop:www.example.com"])
    #expect(harness.notifier.noOpCalls.count == 1)
    #expect(harness.notifier.noOpCalls.first?.domain == "www.example.com")
    #expect(
      harness.notifier.noOpCalls.first?.outcomes
        == [serverID: .alreadyPresent(enabled: true)])
  }

  @Test("A partial write failure schedules one unblockFailed notification")
  func partialFailureSchedulesUnblockFailed() async {
    let addedServer = UUID()
    let failedServer = UUID()
    let unblocker = MockBrowserDomainUnblocking()
    unblocker.tryUnblockStub = makeResult(
      outcome: .unavailable,
      candidateDomains: ["example.com"],
      mutations: [
        "example.com": [
          addedServer: .success(.added),
          failedServer: .failure(.unauthorized)
        ]
      ],
      serverLabels: [failedServer: "Server B"]
    )
    let log = FakeEventLog()
    let harness = makePresenter(
      unblocker: unblocker, log: log, alertAnswer: false, checkEnabled: true)

    await harness.presenter.run(domain: "example.com", duration: 1800) {}

    #expect(
      unblocker.tryUnblockLastArgs
        == BrowserUnblockCall(domain: "example.com", duration: 1800))
    #expect(harness.notifier.scheduledKinds.count == 1)
    let notification = harness.notifier.scheduledKinds.first ?? ""
    #expect(notification.contains("unblockFailed"))
    #expect(notification.contains("example.com"))
    #expect(notification.contains("Server B"))
  }

  @Test("A failed combined write names every failed hostname")
  func failedCombinedWriteNamesFailedHostnames() async {
    let failedServer = UUID()
    let unblocker = MockBrowserDomainUnblocking()
    unblocker.tryUnblockHandler = { domain, _, confirmation in
      #expect(await confirmation(["example.com"]))
      return BrowserDomainUnblockResult(
        outcome: .unavailable,
        requestedDomain: domain,
        candidateDomains: ["example.com", "www.example.com"],
        serverLabels: [failedServer: "Server B"],
        mutations: [
          "example.com": [failedServer: .failure(.network("offline"))],
          "www.example.com": [failedServer: .failure(.network("offline"))]
        ],
        allowedDomains: ["example.com"])
    }
    let log = FakeEventLog()
    let harness = makePresenter(
      unblocker: unblocker, log: log, alertAnswer: true, checkEnabled: true)

    await harness.presenter.run(domain: "example.com", duration: 600) {}

    #expect(harness.alert.requestedDomains == [["example.com"]])
    #expect(unblocker.tryUnblockCallCount == 1)
    #expect(harness.notifier.scheduledKinds.count == 1)
    let notification = harness.notifier.scheduledKinds.first ?? ""
    #expect(notification.contains("unblockFailed"))
    #expect(notification.contains("example.com and www.example.com"))
    #expect(notification.contains("offline"))
  }

  @Test("The alert title formats one and two domains")
  func alertTitleFormatsOneAndTwoDomains() {
    #expect(AllowedSiteAlert.title(for: ["example.com"]) == "Pi-hole isn't blocking example.com")
    #expect(
      AllowedSiteAlert.title(for: ["example.com", "www.example.com"])
        == "Pi-hole isn't blocking example.com and www.example.com"
    )
  }
}

@MainActor
@Suite("Menu domain action routing")
struct DomainActionRoutingTests {
  @Test("A browser-tab action runs the presenter and then the direct write")
  func browserTabActionRunsPresenterThenDirectWrite() async {
    var browserCalls = 0
    var directCalls = 0

    await MenuBarController.unblock(
      from: .browserTab,
      browserUnblock: { direct in
        browserCalls += 1
        await direct()
      },
      directUnblock: { directCalls += 1 })

    #expect(browserCalls == 1)
    #expect(directCalls == 1)
  }

  @Test("A Recently Blocked action skips the presenter")
  func recentlyBlockedActionSkipsPresenter() async {
    var browserCalls = 0
    var directCalls = 0

    await MenuBarController.unblock(
      from: .recentlyBlocked,
      browserUnblock: { _ in browserCalls += 1 },
      directUnblock: { directCalls += 1 })

    #expect(browserCalls == 0)
    #expect(directCalls == 1)
  }

  @Test("A timed Recently Blocked unblock writes the reported host exactly")
  func timedRecentlyBlockedUnblockWritesReportedHost() async {
    let serverID = UUID()
    let unblocker = MockDomainUnblocking()
    let notifier = FakeBrowserUnblockNotifier(log: FakeEventLog())

    await unblocker.unblockReportedDomain(
      "www.example.com",
      duration: 300,
      notifier: notifier,
      failureOrder: [serverID]
    ) { _ in "Server A" }

    #expect(unblocker.unblockCalls == [UnblockCall(domain: "www.example.com", duration: 300, scope: .all)])
  }

  @Test("A permanent Recently Blocked unblock writes the reported host exactly")
  func permanentRecentlyBlockedUnblockWritesReportedHost() async {
    let serverID = UUID()
    let unblocker = MockDomainUnblocking()
    let notifier = FakeBrowserUnblockNotifier(log: FakeEventLog())

    await unblocker.unblockReportedDomain(
      "www.example.com",
      duration: nil,
      notifier: notifier,
      failureOrder: [serverID]
    ) { _ in "Server A" }

    #expect(unblocker.unblockCalls == [UnblockCall(domain: "www.example.com", duration: nil, scope: .all)])
  }

  @Test("A timed Recently Blocked unblock no server accepted schedules a failure")
  func timedRecentlyBlockedFailureSchedulesFailure() async {
    let serverID = UUID()
    let unblocker = MockDomainUnblocking()
    unblocker.unblockStub = [serverID: .failure(.unknown("down"))]
    let notifier = FakeBrowserUnblockNotifier(log: FakeEventLog())

    await unblocker.unblockReportedDomain(
      "www.example.com",
      duration: 300,
      notifier: notifier,
      failureOrder: [serverID]
    ) { _ in "Server A" }

    #expect(notifier.scheduledKinds.count == 1)
    let notification = notifier.scheduledKinds.first ?? ""
    #expect(notification.contains("unblockFailed"))
    #expect(notification.contains("www.example.com"))
  }

  @Test("A permanent Recently Blocked unblock no server accepted schedules nothing")
  func permanentRecentlyBlockedFailureSchedulesNothing() async {
    let serverID = UUID()
    let unblocker = MockDomainUnblocking()
    unblocker.unblockStub = [serverID: .failure(.unknown("down"))]
    let notifier = FakeBrowserUnblockNotifier(log: FakeEventLog())

    await unblocker.unblockReportedDomain(
      "www.example.com",
      duration: nil,
      notifier: notifier,
      failureOrder: [serverID]
    ) { _ in "Server A" }

    #expect(notifier.scheduledKinds.isEmpty)
  }

  @Test("An already present Recently Blocked unblock schedules one no-op notice")
  func alreadyPresentRecentlyBlockedUnblockSchedulesNoOp() async {
    let serverID = UUID()
    let unblocker = MockDomainUnblocking()
    unblocker.unblockStub = [serverID: .success(.alreadyPresent(enabled: true))]
    let notifier = FakeBrowserUnblockNotifier(log: FakeEventLog())

    await unblocker.unblockReportedDomain(
      "www.example.com",
      duration: 300,
      notifier: notifier,
      failureOrder: [serverID]
    ) { _ in "Server A" }

    #expect(notifier.noOpCalls.count == 1)
    #expect(notifier.noOpCalls.first?.domain == "www.example.com")
    #expect(notifier.noOpCalls.first?.outcomes == [serverID: .alreadyPresent(enabled: true)])
  }
}

@MainActor
@Suite("Direct browser unblock feedback")
struct DirectBrowserUnblockFeedbackTests {
  private let serverID = UUID(uuidString: "33333333-3333-3333-3333-333333333333")!

  @Test("Both spellings already present schedule one no-op notice for the requested host")
  func bothSpellingsPresentScheduleOneNotice() {
    let notifier = FakeBrowserUnblockNotifier(log: FakeEventLog())
    let result = makeResult(results: [
      "example.com": [serverID: .success(.alreadyPresent(enabled: true))],
      "www.example.com": [serverID: .success(.alreadyPresent(enabled: true))]
    ])

    notifier.presentDirectBrowserUnblock(result, failureOrder: [serverID]) { _ in "Server A" }

    #expect(notifier.noOpCalls.count == 1)
    #expect(notifier.noOpCalls.first?.domain == "www.example.com")
    #expect(notifier.noOpCalls.first?.outcomes == [serverID: .alreadyPresent(enabled: true)])
    #expect(notifier.scheduledKinds.isEmpty)
  }

  @Test("A spelling that was added schedules nothing")
  func addedSpellingSchedulesNothing() {
    let notifier = FakeBrowserUnblockNotifier(log: FakeEventLog())
    let result = makeResult(results: [
      "example.com": [serverID: .success(.alreadyPresent(enabled: true))],
      "www.example.com": [serverID: .success(.added)]
    ])

    notifier.presentDirectBrowserUnblock(result, failureOrder: [serverID]) { _ in "Server A" }

    #expect(notifier.noOpCalls.isEmpty)
    #expect(notifier.scheduledKinds.isEmpty)
  }

  @Test("A disabled spelling warns even when its sibling was added")
  func disabledSpellingWarnsWhenSiblingWasAdded() {
    let notifier = FakeBrowserUnblockNotifier(log: FakeEventLog())
    let result = makeResult(results: [
      "example.com": [serverID: .success(.alreadyPresent(enabled: false))],
      "www.example.com": [serverID: .success(.added)]
    ])

    notifier.presentDirectBrowserUnblock(result, failureOrder: [serverID]) { _ in "Server A" }

    #expect(notifier.noOpCalls.count == 1)
    #expect(notifier.noOpCalls.first?.domain == "example.com")
    #expect(notifier.noOpCalls.first?.outcomes == [serverID: .alreadyPresent(enabled: false)])
    #expect(notifier.scheduledKinds.isEmpty)
  }

  @Test("A failed spelling schedules one failure and no no-op notice")
  func failedSpellingSchedulesFailure() {
    let error = ServerError.network("offline")
    let notifier = FakeBrowserUnblockNotifier(log: FakeEventLog())
    let result = makeResult(results: [
      "example.com": [serverID: .success(.added)],
      "www.example.com": [serverID: .failure(error)]
    ])

    notifier.presentDirectBrowserUnblock(result, failureOrder: [serverID]) { _ in "Server A" }

    #expect(notifier.noOpCalls.isEmpty)
    #expect(notifier.scheduledKinds.count == 1)
    let notification = notifier.scheduledKinds.first ?? ""
    #expect(notification.contains("unblockFailed"))
    #expect(notification.contains("www.example.com"))
    #expect(notification.contains(error.localizedDescription))
  }

  @Test("Both failed spellings are named in one failure")
  func bothFailedSpellingsAreNamed() {
    let notifier = FakeBrowserUnblockNotifier(log: FakeEventLog())
    let result = makeResult(results: [
      "example.com": [serverID: .failure(.network("offline"))],
      "www.example.com": [serverID: .failure(.network("offline"))]
    ])

    notifier.presentDirectBrowserUnblock(result, failureOrder: [serverID]) { _ in "Server A" }

    #expect(notifier.scheduledKinds.count == 1)
    let notification = notifier.scheduledKinds.first ?? ""
    #expect(notification.contains("example.com and www.example.com"))
  }

  @Test("Every spelling added schedules nothing")
  func everySpellingAddedSchedulesNothing() {
    let notifier = FakeBrowserUnblockNotifier(log: FakeEventLog())
    let result = makeResult(results: [
      "example.com": [serverID: .success(.added)],
      "www.example.com": [serverID: .success(.renewed)]
    ])

    notifier.presentDirectBrowserUnblock(result, failureOrder: [serverID]) { _ in "Server A" }

    #expect(notifier.noOpCalls.isEmpty)
    #expect(notifier.scheduledKinds.isEmpty)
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

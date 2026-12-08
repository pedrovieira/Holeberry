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
    serverLabels: [UUID: String] = [:],
    duration: TimeInterval? = nil
  ) -> BrowserDomainUnblockResult {
    BrowserDomainUnblockResult(
      outcome: outcome,
      requestedDomain: requestedDomain,
      candidateDomains: candidateDomains,
      serverLabels: serverLabels,
      mutations: mutations,
      allowedDomains: allowedDomains,
      partnerSkippedDomains: partnerSkippedDomains,
      duration: duration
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
      confirmUnblockAnyway: alert.confirm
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
    #expect(unblocker.unblockCallCount == 0)
    #expect(unblocker.unblockLastArgs == nil)
    #expect(harness.notifier.noOpCalls.isEmpty)
    #expect(harness.notifier.scheduledKinds.isEmpty)
    #expect(harness.alert.requestedDomains.isEmpty)
    #expect(log.entries.isEmpty)
  }

  @Test("An ALLOW-only result shows the alert without notifications")
  func allowOnlyShowsAlertWithoutNotifications() async {
    let unblocker = MockBrowserDomainUnblocking()
    unblocker.unblockStub = makeResult(
      candidateDomains: ["example.com", "www.example.com"],
      allowedDomains: ["example.com", "www.example.com"],
      duration: 1800)
    let log = FakeEventLog()
    let harness = makePresenter(
      unblocker: unblocker, log: log, alertAnswer: false, checkEnabled: true)

    await harness.presenter.run(domain: "example.com", duration: 1800) {}

    #expect(
      unblocker.unblockLastArgs
        == BrowserUnblockCall(domain: "example.com", duration: 1800))
    #expect(log.entries == ["alert"])
    #expect(harness.alert.requestedDomains == [["example.com", "www.example.com"]])
    #expect(harness.notifier.noOpCalls.isEmpty)
    #expect(harness.notifier.scheduledKinds.isEmpty)
    #expect(unblocker.unblockAnywayCallCount == 0)
  }

  @Test("Unblock Anyway writes the skipped hostnames with the chosen duration")
  func unblockAnywayWritesSkippedHostnamesWithChosenDuration() async {
    let unblocker = MockBrowserDomainUnblocking()
    unblocker.unblockStub = makeResult(
      candidateDomains: ["example.com", "www.example.com"],
      allowedDomains: ["example.com", "www.example.com"],
      duration: 1800)
    let log = FakeEventLog()
    let harness = makePresenter(
      unblocker: unblocker, log: log, alertAnswer: true, checkEnabled: true)

    await harness.presenter.run(domain: "example.com", duration: 1800) {}

    #expect(
      unblocker.unblockLastArgs
        == BrowserUnblockCall(domain: "example.com", duration: 1800))
    #expect(
      unblocker.unblockAnywayLastArgs
        == BrowserUnblockAnywayCall(
          hostnames: ["example.com", "www.example.com"],
          requestedDomain: "example.com",
          duration: 1800
        ))
  }

  @Test("The alert uses ALLOW domains while Unblock Anyway writes every skipped hostname")
  func alertUsesAllowedDomainsWhileUnblockAnywayWritesSkippedHostnames() async {
    let unblocker = MockBrowserDomainUnblocking()
    unblocker.unblockStub = makeResult(
      candidateDomains: ["example.com", "www.example.com"],
      allowedDomains: ["example.com"],
      partnerSkippedDomains: ["www.example.com"],
      duration: 900)
    let log = FakeEventLog()
    let harness = makePresenter(
      unblocker: unblocker, log: log, alertAnswer: true, checkEnabled: true)

    await harness.presenter.run(domain: "example.com", duration: 900) {}

    #expect(unblocker.unblockLastArgs == BrowserUnblockCall(domain: "example.com", duration: 900))
    #expect(harness.alert.requestedDomains == [["example.com"]])
    #expect(
      unblocker.unblockAnywayLastArgs
        == BrowserUnblockAnywayCall(
          hostnames: ["example.com", "www.example.com"],
          requestedDomain: "example.com",
          duration: 900
        ))
  }

  @Test("A partner-only skip does not show the alert")
  func partnerOnlySkipDoesNotShowAlert() async {
    let unblocker = MockBrowserDomainUnblocking()
    unblocker.unblockStub = makeResult(
      candidateDomains: ["example.com", "www.example.com"],
      partnerSkippedDomains: ["www.example.com"],
      duration: 900)
    let log = FakeEventLog()
    let harness = makePresenter(
      unblocker: unblocker, log: log, alertAnswer: true, checkEnabled: true)

    await harness.presenter.run(domain: "example.com", duration: 900) {}

    #expect(unblocker.unblockLastArgs == BrowserUnblockCall(domain: "example.com", duration: 900))
    #expect(harness.alert.requestedDomains.isEmpty)
    #expect(unblocker.unblockAnywayCallCount == 0)
  }

  @Test("A mixed result schedules the no-op notification before the alert")
  func mixedResultNotifiesBeforeAlert() async {
    let serverID = UUID()
    let unblocker = MockBrowserDomainUnblocking()
    unblocker.unblockStub = makeResult(
      candidateDomains: ["example.com", "www.example.com"],
      allowedDomains: ["example.com"],
      mutations: ["www.example.com": [serverID: .success(.alreadyPresent(enabled: true))]],
      duration: 1800
    )
    let log = FakeEventLog()
    let harness = makePresenter(
      unblocker: unblocker, log: log, alertAnswer: false, checkEnabled: true)

    await harness.presenter.run(domain: "example.com", duration: 1800) {}

    #expect(
      unblocker.unblockLastArgs
        == BrowserUnblockCall(domain: "example.com", duration: 1800))
    #expect(log.entries == ["noop:www.example.com", "alert"])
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
    unblocker.unblockStub = makeResult(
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
      unblocker.unblockLastArgs
        == BrowserUnblockCall(domain: "example.com", duration: 1800))
    #expect(harness.notifier.scheduledKinds.count == 1)
    let notification = harness.notifier.scheduledKinds.first ?? ""
    #expect(notification.contains("unblockFailed"))
    #expect(notification.contains("example.com"))
    #expect(notification.contains("Server B"))
  }

  @Test("A failed Unblock Anyway write names the failed hostnames")
  func failedUnblockAnywayWriteNamesFailedHostnames() async {
    let failedServer = UUID()
    let unblocker = MockBrowserDomainUnblocking()
    unblocker.unblockStub = makeResult(
      candidateDomains: ["example.com", "www.example.com"],
      allowedDomains: ["example.com"],
      partnerSkippedDomains: ["www.example.com"],
      duration: 600)
    unblocker.unblockAnywayStub = makeResult(
      outcome: .unavailable,
      candidateDomains: ["example.com", "www.example.com"],
      mutations: [
        "example.com": [failedServer: .failure(.network("offline"))],
        "www.example.com": [failedServer: .failure(.network("offline"))]
      ],
      serverLabels: [failedServer: "Server B"],
      duration: 600
    )
    let log = FakeEventLog()
    let harness = makePresenter(
      unblocker: unblocker, log: log, alertAnswer: true, checkEnabled: true)

    await harness.presenter.run(domain: "example.com", duration: 600) {}

    #expect(unblocker.unblockLastArgs == BrowserUnblockCall(domain: "example.com", duration: 600))
    #expect(harness.alert.requestedDomains == [["example.com"]])
    #expect(
      unblocker.unblockAnywayLastArgs
        == BrowserUnblockAnywayCall(
          hostnames: ["example.com", "www.example.com"],
          requestedDomain: "example.com",
          duration: 600
        ))
    #expect(harness.notifier.scheduledKinds.count == 1)
    let notification = harness.notifier.scheduledKinds.first ?? ""
    #expect(notification.contains("unblockFailed"))
    #expect(notification.contains("example.com and www.example.com"))
    #expect(notification.contains("offline"))
  }

  @Test("The alert title formats one and two domains")
  func alertTitleFormatsOneAndTwoDomains() {
    #expect(AllowedSiteAlert.title(for: ["example.com"]) == "example.com isn't blocked by Pi-hole")
    #expect(
      AllowedSiteAlert.title(for: ["example.com", "www.example.com"])
        == "example.com and www.example.com aren't blocked by Pi-hole"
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

    await MenuBarController.route(
      source: .browserTab,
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

    await MenuBarController.route(
      source: .recentlyBlocked,
      browserUnblock: { _ in browserCalls += 1 },
      directUnblock: { directCalls += 1 })

    #expect(browserCalls == 0)
    #expect(directCalls == 1)
  }
}

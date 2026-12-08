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
    allowedDomains: [String] = [],
    mutations: [String: [UUID: Result<DomainUnblockOutcome, ServerError>]] = [:],
    serverLabels: [UUID: String] = [:],
    duration: TimeInterval? = nil
  ) -> BrowserDomainUnblockResult {
    BrowserDomainUnblockResult(
      outcome: outcome,
      requestedDomain: requestedDomain,
      serverLabels: serverLabels,
      mutations: mutations,
      allowedDomains: allowedDomains,
      duration: duration
    )
  }

  private struct Harness {
    let presenter: BrowserDomainUnblockPresenter
    let notifier: FakeBrowserUnblockNotifier
    let alert: FakeAllowedSiteAlert
  }

  private func makePresenter(
    unblocker: MockBrowserDomainUnblocking,
    log: FakeEventLog,
    alertAnswer: Bool,
    checkEnabled: Bool
  ) -> Harness {
    let notifier = FakeBrowserUnblockNotifier(log: log)
    let alert = FakeAllowedSiteAlert(log: log, answer: alertAnswer)
    let presenter = BrowserDomainUnblockPresenter(
      unblocker: unblocker,
      notifier: notifier,
      serverCatalog: MockServerOperator(),
      alert: alert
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
    #expect(harness.notifier.noOpCalls.isEmpty)
    #expect(harness.notifier.scheduledKinds.isEmpty)
    #expect(harness.alert.requestedDomains.isEmpty)
    #expect(log.entries.isEmpty)
  }

  @Test("An ALLOW-only result shows the alert without notifications")
  func allowOnlyShowsAlertWithoutNotifications() async {
    let unblocker = MockBrowserDomainUnblocking()
    unblocker.unblockStub = makeResult(allowedDomains: ["example.com", "www.example.com"])
    let log = FakeEventLog()
    let harness = makePresenter(
      unblocker: unblocker, log: log, alertAnswer: false, checkEnabled: true)

    await harness.presenter.run(domain: "example.com", duration: 1800) {}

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
      allowedDomains: ["example.com", "www.example.com"], duration: 1800)
    let log = FakeEventLog()
    let harness = makePresenter(
      unblocker: unblocker, log: log, alertAnswer: true, checkEnabled: true)

    await harness.presenter.run(domain: "example.com", duration: 1800) {}

    #expect(
      unblocker.unblockAnywayLastArgs
        == BrowserUnblockAnywayCall(
          hostnames: ["example.com", "www.example.com"],
          requestedDomain: "example.com",
          duration: 1800
        ))
  }

  @Test("A mixed result schedules the no-op notification before the alert")
  func mixedResultNotifiesBeforeAlert() async {
    let serverID = UUID()
    let unblocker = MockBrowserDomainUnblocking()
    unblocker.unblockStub = makeResult(
      allowedDomains: ["example.com"],
      mutations: ["www.example.com": [serverID: .success(.alreadyPresent(enabled: true))]]
    )
    let log = FakeEventLog()
    let harness = makePresenter(
      unblocker: unblocker, log: log, alertAnswer: false, checkEnabled: true)

    await harness.presenter.run(domain: "example.com", duration: 1800) {}

    #expect(log.entries == ["noop:www.example.com", "alert"])
  }

  @Test("A partial write failure schedules one unblockFailed notification")
  func partialFailureSchedulesUnblockFailed() async {
    let addedServer = UUID()
    let failedServer = UUID()
    let unblocker = MockBrowserDomainUnblocking()
    unblocker.unblockStub = makeResult(
      outcome: .unavailable,
      mutations: [
        "example.com": [
          addedServer: .success(.added),
          failedServer: .failure(.unauthorized)
        ]
      ]
    )
    let log = FakeEventLog()
    let harness = makePresenter(
      unblocker: unblocker, log: log, alertAnswer: false, checkEnabled: true)

    await harness.presenter.run(domain: "example.com", duration: 1800) {}

    #expect(harness.notifier.scheduledKinds.count == 1)
    let notification = harness.notifier.scheduledKinds.first ?? ""
    #expect(notification.contains("unblockFailed"))
    #expect(notification.contains("example.com"))
  }

  @Test("The alert title formats one and two domains")
  func alertTitleFormatsOneAndTwoDomains() {
    #expect(NSAllowedSiteAlert.title(for: ["example.com"]) == "example.com isn't blocked by Pi-hole")
    #expect(
      NSAllowedSiteAlert.title(for: ["example.com", "www.example.com"])
        == "example.com and www.example.com aren't blocked by Pi-hole"
    )
  }
}

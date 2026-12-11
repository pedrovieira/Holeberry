import Defaults
import Foundation
import HoleberryCore
import HoleberryCoreTestSupport
import Testing

// Inventory rows 65-72: UnblockEndedNotifier wiring and dedupe.
@Suite("Unblock ended notifier")
@MainActor
struct UnblockEndedNotifierTests {
  private let t0 = Date(timeIntervalSince1970: 1_000_000)

  private final class MutableClock {
    var now: Date
    init(_ now: Date) { self.now = now }
  }

  private func server(_ id: UUID, label: String) -> ServerConfig {
    ServerConfig(id: id, label: label, url: "http://\(label.lowercased()).local", version: .v6)
  }

  private func makePoller(serverOperator: MockServerOperator) -> ServerStatusPoller {
    ServerStatusPoller(
      serverOperator: serverOperator,
      networkInterface: MockLocalIPAddressResolver(),
      pollingInterval: 3600,
      defaultsSuite: TestDefaults.makeSuite(),
      scheduler: MockPollScheduler(),
      timerManager: TimerManager(),
      gravityUpdater: MockGravityUpdater()
    )
  }

  private func makeNotifier(
    poller: ServerStatusPoller,
    serverOperator: MockServerOperator,
    coordinator: NotificationCoordinator,
    notificationCenter: NotificationCenter = NotificationCenter(),
    now: @escaping () -> Date
  ) -> UnblockEndedNotifier {
    UnblockEndedNotifier(
      statusMonitor: poller,
      serverCatalog: serverOperator,
      notificationCoordinator: coordinator,
      notificationCenter: notificationCenter,
      now: now
    )
  }

  private func postDomain(_ domain: String, on center: NotificationCenter) {
    center.post(
      name: .domainUnblockExpired,
      object: nil,
      userInfo: [AppNotificationUserInfoKey.domain: domain]
    )
  }

  @Test("init installs the blocking-restored callback")
  func initInstallsCallback() {
    let serverOperator = MockServerOperator()
    let poller = makePoller(serverOperator: serverOperator)
    let center = MockUserNotificationCenter()
    let coordinator = makeNotificationCoordinator(center: center)
    let notificationCenter = NotificationCenter()
    let now: () -> Date = { self.t0 }
    let notifier = makeNotifier(
      poller: poller,
      serverOperator: serverOperator,
      coordinator: coordinator,
      notificationCenter: notificationCenter,
      now: now
    )

    #expect(poller.onBlockingRestoredAutomatically != nil)
    withExtendedLifetime(notifier) {}
  }

  @Test("a single server posts the generic copy")
  func singleServerUnblockEnded() {
    let home = UUID()
    let serverOperator = MockServerOperator()
    serverOperator.servers = [server(home, label: "Home")]
    let poller = makePoller(serverOperator: serverOperator)
    let center = MockUserNotificationCenter()
    let coordinator = makeNotificationCoordinator(center: center)
    let notificationCenter = NotificationCenter()
    let now: () -> Date = { self.t0 }
    let notifier = makeNotifier(
      poller: poller,
      serverOperator: serverOperator,
      coordinator: coordinator,
      notificationCenter: notificationCenter,
      now: now
    )

    poller.onBlockingRestoredAutomatically?([home])

    #expect(center.addCallCount == 1)
    #expect(center.addedRequests[0].content.body == "Blocking is active again.")
    withExtendedLifetime(notifier) {}
  }

  @Test("two servers name both restored instances")
  func twoServersUnblockEnded() {
    let home = UUID()
    let office = UUID()
    let serverOperator = MockServerOperator()
    serverOperator.servers = [server(home, label: "Home"), server(office, label: "Office")]
    let poller = makePoller(serverOperator: serverOperator)
    let center = MockUserNotificationCenter()
    let coordinator = makeNotificationCoordinator(center: center)
    let notificationCenter = NotificationCenter()
    let now: () -> Date = { self.t0 }
    let notifier = makeNotifier(
      poller: poller,
      serverOperator: serverOperator,
      coordinator: coordinator,
      notificationCenter: notificationCenter,
      now: now
    )

    poller.onBlockingRestoredAutomatically?([home, office])

    #expect(center.addCallCount == 1)
    #expect(center.addedRequests[0].content.body == "Blocking is active again on Home, Office.")
    withExtendedLifetime(notifier) {}
  }

  @Test("a domain expiry posts its own notification")
  func domainUnblockExpired() async {
    let serverOperator = MockServerOperator()
    let poller = makePoller(serverOperator: serverOperator)
    let center = MockUserNotificationCenter()
    let coordinator = makeNotificationCoordinator(center: center)
    let notificationCenter = NotificationCenter()
    let now: () -> Date = { self.t0 }
    let notifier = makeNotifier(
      poller: poller,
      serverOperator: serverOperator,
      coordinator: coordinator,
      notificationCenter: notificationCenter,
      now: now
    )

    postDomain("a.com", on: notificationCenter)
    await waitUntil { center.addCallCount == 1 }

    #expect(center.addedRequests[0].content.body == "a.com is blocked again.")
    withExtendedLifetime(notifier) {}
  }

  @Test("a domain expiry without a string domain posts nothing")
  func malformedDomainExpiry() async {
    let serverOperator = MockServerOperator()
    let poller = makePoller(serverOperator: serverOperator)
    let center = MockUserNotificationCenter()
    let coordinator = makeNotificationCoordinator(center: center)
    let notificationCenter = NotificationCenter()
    let now: () -> Date = { self.t0 }
    let notifier = makeNotifier(
      poller: poller,
      serverOperator: serverOperator,
      coordinator: coordinator,
      notificationCenter: notificationCenter,
      now: now
    )

    notificationCenter.post(name: .domainUnblockExpired, object: nil)
    notificationCenter.post(
      name: .domainUnblockExpired,
      object: nil,
      userInfo: [AppNotificationUserInfoKey.domain: 42]
    )
    await settle()

    #expect(center.addCallCount == 0)
    withExtendedLifetime(notifier) {}
  }

  @Test("the same domain notifies again after the dedupe window")
  func dedupeWiring() async {
    let serverOperator = MockServerOperator()
    let poller = makePoller(serverOperator: serverOperator)
    let center = MockUserNotificationCenter()
    let coordinator = makeNotificationCoordinator(center: center)
    let notificationCenter = NotificationCenter()
    let clock = MutableClock(t0)
    let now: () -> Date = { clock.now }
    let notifier = makeNotifier(
      poller: poller,
      serverOperator: serverOperator,
      coordinator: coordinator,
      notificationCenter: notificationCenter,
      now: now
    )

    postDomain("a.com", on: notificationCenter)
    await waitUntil { center.addCallCount == 1 }

    clock.now = t0.addingTimeInterval(60)
    postDomain("a.com", on: notificationCenter)
    await waitUntil { center.addCallCount == 2 }
    withExtendedLifetime(notifier) {}
  }

  @Test("a gated domain event still starts the dedupe window")
  func gatedEventStartsWindow() async {
    let suite = TestDefaults.makeSuite()
    Defaults[.notifyWhenDomainUnblockEnds(suite: suite)] = false
    let serverOperator = MockServerOperator()
    let poller = makePoller(serverOperator: serverOperator)
    let center = MockUserNotificationCenter()
    let coordinator = makeNotificationCoordinator(center: center, defaultsSuite: suite)
    let notificationCenter = NotificationCenter()
    let now: () -> Date = { self.t0 }
    let notifier = makeNotifier(
      poller: poller,
      serverOperator: serverOperator,
      coordinator: coordinator,
      notificationCenter: notificationCenter,
      now: now
    )

    postDomain("a.com", on: notificationCenter)
    await settle()
    #expect(center.addCallCount == 0)

    Defaults[.notifyWhenDomainUnblockEnds(suite: suite)] = true
    postDomain("a.com", on: notificationCenter)
    await settle()
    #expect(center.addCallCount == 0)

    postDomain("b.com", on: notificationCenter)
    await waitUntil { center.addCallCount == 1 }
    #expect(center.addedRequests[0].content.body == "b.com is blocked again.")
    withExtendedLifetime(notifier) {}
  }

  @Test("released notifier ignores later events")
  func releasedNotifierIgnoresEvents() async {
    let home = UUID()
    let serverOperator = MockServerOperator()
    serverOperator.servers = [server(home, label: "Home")]
    let poller = makePoller(serverOperator: serverOperator)
    let center = MockUserNotificationCenter()
    let coordinator = makeNotificationCoordinator(center: center)
    let notificationCenter = NotificationCenter()
    let now: () -> Date = { self.t0 }
    var notifier: UnblockEndedNotifier? = makeNotifier(
      poller: poller,
      serverOperator: serverOperator,
      coordinator: coordinator,
      notificationCenter: notificationCenter,
      now: now
    )
    weak var weakNotifier = notifier

    notifier = nil
    #expect(weakNotifier == nil)

    poller.onBlockingRestoredAutomatically?([home])
    postDomain("a.com", on: notificationCenter)
    await settle()
    #expect(center.addCallCount == 0)
  }
}

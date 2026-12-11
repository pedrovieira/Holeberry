import Foundation
import HoleberryCore
import Testing

// Inventory rows 34-45: server-name selection and domain dedupe.
@Suite("Unblock ended notification logic")
@MainActor
struct UnblockEndedNotificationLogicTests {
  private let home = UUID()
  private let office = UUID()
  private let t0 = Date(timeIntervalSince1970: 1_000_000)

  private func server(_ id: UUID, label: String?) -> ServerConfig {
    ServerConfig(id: id, label: label, url: "http://\(id.uuidString).local", version: .v6)
  }

  @Test("no configured servers produce no names")
  func noServers() {
    let names = UnblockEndedNotifier.serverNames(servers: [], restoredIDs: [home]) { _ in "Home" }
    #expect(names.isEmpty)
  }

  @Test("a single instance needs no name")
  func singleServer() {
    let servers = [server(home, label: "Home")]
    let names = UnblockEndedNotifier.serverNames(servers: servers, restoredIDs: [home]) { _ in "Home" }
    #expect(names.isEmpty)
  }

  @Test("multiple restored servers keep server order")
  func multipleServersInOrder() {
    let servers = [server(office, label: "Office"), server(home, label: "Home")]
    let labels: [UUID: String] = [home: "Home", office: "Office"]
    let names = UnblockEndedNotifier.serverNames(servers: servers, restoredIDs: [home, office]) { labels[$0] }
    #expect(names == ["Office", "Home"])
  }

  @Test("only the restored server is named")
  func oneOfTwoRestored() {
    let servers = [server(home, label: "Home"), server(office, label: "Office")]
    let names = UnblockEndedNotifier.serverNames(servers: servers, restoredIDs: [office]) {
      $0 == self.office ? "Office" : "Home"
    }
    #expect(names == ["Office"])
  }

  @Test("a missing label is dropped, not replaced with Pi-hole")
  func missingLabelDropped() {
    let servers = [server(home, label: "Home"), server(office, label: nil)]
    let names = UnblockEndedNotifier.serverNames(servers: servers, restoredIDs: [office]) { _ in nil }
    #expect(names.isEmpty)
  }

  @Test("unknown or empty restored IDs produce no names")
  func unknownOrEmptyIDs() {
    let servers = [server(home, label: "Home"), server(office, label: "Office")]
    let labels: [UUID: String] = [home: "Home", office: "Office"]
    let unknown = UnblockEndedNotifier.serverNames(servers: servers, restoredIDs: [UUID()]) { labels[$0] }
    #expect(unknown.isEmpty)
    let empty = UnblockEndedNotifier.serverNames(servers: servers, restoredIDs: []) { labels[$0] }
    #expect(empty.isEmpty)
  }

  @Test("first event for a domain notifies")
  func dedupeFirstEvent() {
    var dedupe = DomainUnblockNotificationDedupe()
    var notified = dedupe.shouldNotify(domain: "a.com", now: t0)
    #expect(notified)
  }

  @Test("the same domain is suppressed just under the window")
  func dedupeUnderWindow() {
    var dedupe = DomainUnblockNotificationDedupe()
    var notified = dedupe.shouldNotify(domain: "a.com", now: t0)
    #expect(notified)
    notified = dedupe.shouldNotify(domain: "a.com", now: t0.addingTimeInterval(59.999))
    #expect(!notified)
  }

  @Test("the same domain notifies again at exactly the window")
  func dedupeAtWindow() {
    var dedupe = DomainUnblockNotificationDedupe()
    var notified = dedupe.shouldNotify(domain: "a.com", now: t0)
    #expect(notified)
    notified = dedupe.shouldNotify(domain: "a.com", now: t0.addingTimeInterval(60))
    #expect(notified)
  }

  @Test("a suppressed event does not extend the window")
  func dedupeSuppressedEventDoesNotExtend() {
    var dedupe = DomainUnblockNotificationDedupe()
    var notified = dedupe.shouldNotify(domain: "a.com", now: t0)
    #expect(notified)
    notified = dedupe.shouldNotify(domain: "a.com", now: t0.addingTimeInterval(30))
    #expect(!notified)
    notified = dedupe.shouldNotify(domain: "a.com", now: t0.addingTimeInterval(61))
    #expect(notified)
  }

  @Test("only the last domain is remembered")
  func dedupeRemembersOnlyLastDomain() {
    var dedupe = DomainUnblockNotificationDedupe()
    var notified = dedupe.shouldNotify(domain: "a.com", now: t0)
    #expect(notified)
    notified = dedupe.shouldNotify(domain: "b.com", now: t0.addingTimeInterval(1))
    #expect(notified)
    notified = dedupe.shouldNotify(domain: "a.com", now: t0.addingTimeInterval(2))
    #expect(notified)
  }

  @Test("a backwards clock stays inside the window")
  func dedupeBackwardsClock() {
    var dedupe = DomainUnblockNotificationDedupe()
    var notified = dedupe.shouldNotify(domain: "a.com", now: t0)
    #expect(notified)
    notified = dedupe.shouldNotify(domain: "a.com", now: t0.addingTimeInterval(-10))
    #expect(!notified)
  }
}

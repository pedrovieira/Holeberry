import Foundation
import HoleberryCore
import HoleberryCoreTestSupport
import Testing

// Inventory rows 73-74: GravityOutcomeNotifier label lookup through the
// coordinator.
@Suite("Gravity outcome notifier")
@MainActor
struct GravityOutcomeNotifierTests {
  private func server(_ id: UUID, label: String) -> ServerConfig {
    ServerConfig(id: id, label: label, url: "http://\(label.lowercased()).local", version: .v6)
  }

  @Test("a failed server is named with its error category")
  func namesFailedServer() {
    let home = UUID()
    let office = UUID()
    let serverOperator = MockServerOperator()
    serverOperator.servers = [server(home, label: "Home"), server(office, label: "Office")]
    let center = MockUserNotificationCenter()
    let coordinator = makeNotificationCoordinator(center: center)
    let notifier = GravityOutcomeNotifier(
      notificationCoordinator: coordinator,
      serverCatalog: serverOperator
    )

    notifier.notify([home: .succeeded, office: .failed(.unauthorized)])

    #expect(center.addCallCount == 1)
    #expect(center.addedRequests[0].content.subtitle == "Server Office failed with authentication")
  }

  @Test("an unknown server falls back to Pi-hole")
  func unknownServerFallsBack() {
    let home = UUID()
    let unknown = UUID()
    let serverOperator = MockServerOperator()
    serverOperator.servers = [server(home, label: "Home")]
    let center = MockUserNotificationCenter()
    let coordinator = makeNotificationCoordinator(center: center)
    let notifier = GravityOutcomeNotifier(
      notificationCoordinator: coordinator,
      serverCatalog: serverOperator
    )

    notifier.notify([home: .succeeded, unknown: .failed(.network("x"))])

    #expect(center.addCallCount == 1)
    #expect(center.addedRequests[0].content.subtitle == "Server Pi-hole failed with network")
  }
}

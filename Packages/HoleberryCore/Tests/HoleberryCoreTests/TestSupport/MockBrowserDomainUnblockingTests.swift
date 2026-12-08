import Foundation
import HoleberryCoreTestSupport
import Testing

@testable import HoleberryCore

@MainActor
@Suite("MockBrowserDomainUnblocking")
struct MockBrowserDomainUnblockingTests {
  @Test(arguments: [
    BrowserDomainUnblockOutcome.processed, .notBlocked, .unavailable,
    .noServers, .inProgress, .cancelled, .failed(.unauthorized)
  ])
  func returnsEachOutcome(outcome: BrowserDomainUnblockOutcome) async {
    let mock = MockBrowserDomainUnblocking()
    mock.unblockStub = BrowserDomainUnblockResult(outcome: outcome, requestedDomain: "example.com")
    #expect(await mock.unblock(domain: "example.com", duration: 60).outcome == outcome)
    #expect(mock.unblockCallCount == 1)
    #expect(mock.unblockLastArgs == BrowserUnblockCall(domain: "example.com", duration: 60))
  }

  @Test func handlerOverridesStubAndPreservesNilDuration() async {
    let mock = MockBrowserDomainUnblocking()
    mock.unblockHandler = { domain, duration in
      BrowserDomainUnblockResult(outcome: duration == nil ? .processed : .notBlocked, requestedDomain: domain)
    }
    #expect(await mock.unblock(domain: "example.com", duration: 60).outcome == .notBlocked)
    #expect(await mock.unblock(domain: "www.example.com", duration: nil).outcome == .processed)
    #expect(mock.unblockCallCount == 2)
    #expect(mock.unblockLastArgs == BrowserUnblockCall(domain: "www.example.com", duration: nil))
  }

  @Test func unblockAnywayTracksStubHandlerAndArgs() async {
    let mock = MockBrowserDomainUnblocking()
    let expected = BrowserDomainUnblockResult(
      outcome: .processed, requestedDomain: "example.com", duration: 60)
    mock.unblockAnywayStub = expected

    let result = await mock.unblockAnyway(
      hostnames: ["example.com"], requestedDomain: "example.com", duration: 60)

    #expect(result.outcome == .processed)
    #expect(result.duration == 60)
    #expect(mock.unblockAnywayCallCount == 1)
    #expect(
      mock.unblockAnywayLastArgs
        == BrowserUnblockAnywayCall(
          hostnames: ["example.com"], requestedDomain: "example.com", duration: 60))

    mock.unblockAnywayHandler = { _, requestedDomain, duration in
      BrowserDomainUnblockResult(
        outcome: duration == nil ? .processed : .notBlocked, requestedDomain: requestedDomain)
    }
    let handled = await mock.unblockAnyway(
      hostnames: ["www.example.com"], requestedDomain: "www.example.com", duration: nil)

    #expect(handled.outcome == .processed)
    #expect(mock.unblockAnywayCallCount == 2)
  }
}

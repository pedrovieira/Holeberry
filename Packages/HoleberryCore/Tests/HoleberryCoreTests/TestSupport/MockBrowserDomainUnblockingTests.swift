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
    mock.tryUnblockStub = BrowserDomainUnblockResult(outcome: outcome, requestedDomain: "example.com")
    #expect(
      await mock.tryUnblock(domain: "example.com", duration: 60) { _ in false }.outcome == outcome)
    #expect(mock.tryUnblockCallCount == 1)
    #expect(mock.tryUnblockLastArgs == BrowserUnblockCall(domain: "example.com", duration: 60))
  }

  @Test func handlerOverridesStubAndPreservesNilDuration() async {
    let mock = MockBrowserDomainUnblocking()
    mock.tryUnblockHandler = { domain, duration, confirmation in
      #expect(await confirmation(["example.com"]) == false)
      return BrowserDomainUnblockResult(
        outcome: duration == nil ? .processed : .notBlocked, requestedDomain: domain)
    }
    #expect(
      await mock.tryUnblock(domain: "example.com", duration: 60) { _ in false }.outcome == .notBlocked)
    #expect(
      await mock.tryUnblock(domain: "www.example.com", duration: nil) { _ in false }.outcome == .processed)
    #expect(mock.tryUnblockCallCount == 2)
    #expect(mock.tryUnblockLastArgs == BrowserUnblockCall(domain: "www.example.com", duration: nil))
  }
}

import Foundation
import HoleberryCoreTestSupport
import Testing

@testable import HoleberryCore

/// Meta-tests verifying that `MockPiholeAPI` — the test double used across the
/// test suite — correctly stubs return values, tracks call counts, captures
/// parameters, and propagates injected failures. If these pass, a failure in
/// another test that uses the mock is a real bug, not a broken mock.
@Suite("MockPiholeAPI")
@MainActor
struct MockPiholeAPITests {
  @Test func checkStatus() async throws {
    let mock = MockPiholeAPI()
    mock.checkStatusStub = .success(.disabled(remainingSeconds: 30))
    let status = try await mock.checkStatus()
    #expect(status == .disabled(remainingSeconds: 30))
    #expect(mock.checkStatusCallCount == 1)
  }

  @Test func setBlocking() async throws {
    let mock = MockPiholeAPI()
    try await mock.setBlocking(enabled: false, duration: 300)
    #expect(mock.setBlockingCallCount == 1)
    #expect(mock.setBlockingLastEnabled == false)
    #expect(mock.setBlockingLastDuration == 300)
  }

  @Test(arguments: [DomainAddOutcome.added, .alreadyPresent])
  func addDomain(expected: DomainAddOutcome) async throws {
    let mock = MockPiholeAPI()
    mock.addDomainStub = .success(expected)
    let result = try await mock.addDomain("test.com", to: .allow, comment: "test-uuid")
    #expect(result == expected)
    #expect(mock.addDomainCallCount == 1)
    #expect(mock.addDomainLastDomain == "test.com")
    #expect(mock.addDomainLastList == .allow)
    #expect(mock.addDomainLastComment == "test-uuid")
  }

  @Test func failureInjection() async {
    let mock = MockPiholeAPI()
    mock.checkStatusStub = .failure(ServerError.unauthorized)
    await #expect(throws: ServerError.unauthorized) {
      try await mock.checkStatus()
    }
  }

  @Test func queuedAddResultsCaptureEveryComment() async throws {
    let mock = MockPiholeAPI()
    mock.addDomainStubQueue = [.failure(ServerError.network("lost")), .success(.alreadyPresent)]
    await #expect(throws: ServerError.network("lost")) {
      try await mock.addDomain("test.com", to: .allow, comment: "first-token")
    }
    #expect(try await mock.addDomain("test.com", to: .allow, comment: nil) == .alreadyPresent)
    #expect(mock.addDomainComments == ["first-token", nil])
    #expect(mock.addDomainCallCount == 2)
  }

  @Test func deleteDomain() async throws {
    let mock = MockPiholeAPI()
    try await mock.deleteDomain("test.com", from: .deny)
    #expect(mock.deleteDomainCallCount == 1)
    #expect(mock.deleteDomainLastDomain == "test.com")
    #expect(mock.deleteDomainLastList == .deny)
  }

  @Test func refreshBlocklists() async throws {
    let mock = MockPiholeAPI()
    try await mock.refreshBlocklists()
    #expect(mock.refreshBlocklistsCallCount == 1)

    mock.refreshBlocklistsStub = .failure(ServerError.network("down"))
    await #expect(throws: ServerError.network("down")) {
      try await mock.refreshBlocklists()
    }
  }
}

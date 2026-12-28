import Foundation
import HoleberryCoreTestSupport
import Testing

@testable import HoleberryCore

// MARK: - Helpers

/// Build a 200 auth response with the given SID.
private func makeAuthResponse(sid: String = "test-sid", totp: Bool = false) -> Data {
  let json =
    "{\"session\":{\"sid\":\"\(sid)\",\"csrf\":\"test-csrf\",\"validity\":3600,\"totp\":\(totp)}}"
  return Data(json.utf8)
}

/// Build the EMPTYPASS response FTL sends when no password is set (null SID).
private func makeEmptyPassResponse() -> Data {
  Data(#"{"session":{"sid":null,"csrf":null,"validity":-1,"totp":false}}"#.utf8)
}

/// The body FTL sends when the main password is correct but 2FA is on.
private func makeTwoFactorRequiredResponse(message: String = "No 2FA token found in JSON payload") -> Data {
  Data(#"{"error":{"key":"bad_request","message":"\#(message)","hint":null},"took":0.0003}"#.utf8)
}

/// Build an HTTPURLResponse with the given status code.
private func makeHTTPResponse(statusCode: Int = 200) -> HTTPURLResponse? {
  guard let url = URL(string: "http://192.168.1.100/api/auth") else { return nil }
  return HTTPURLResponse(url: url, statusCode: statusCode, httpVersion: "HTTP/1.1", headerFields: nil)
}

/// Build an HTTPURLResponse or fail the test with a readable error.
private func requireHTTPResponse(statusCode: Int = 200) throws -> HTTPURLResponse {
  guard let response = makeHTTPResponse(statusCode: statusCode) else {
    throw ServerError.unknown("Failed to create test response")
  }
  return response
}

// MARK: - Tests

@Suite("AuthV6SessionProvider")
final class AuthV6SessionProviderTests {
  private let mockSession = MockURLSession()
  private let host = URL(string: "http://192.168.1.100")!

  private func makeSession(credential: String = "test-password") -> AuthV6SessionProvider {
    AuthV6SessionProvider(host: host, password: credential, urlSession: mockSession)
  }

  /// Operation that always succeeds with 200 and returns the SID.
  private nonisolated static let alwaysSucceed: @Sendable (String) async throws -> (String, HTTPURLResponse) = { sid in
    guard let response = makeHTTPResponse() else {
      throw ServerError.unknown("Failed to create test response")
    }
    return (sid, response)
  }

  /// Operation that sends one API request through `mockSession` and returns the response body.
  private nonisolated static func makeOperation(
    session mockSession: MockURLSession
  ) -> @Sendable (String) async throws -> (String, HTTPURLResponse) {
    { sid in
      var request = URLRequest(url: URL(string: "http://192.168.1.100/api/test")!)
      if !sid.isEmpty {
        request.setValue(sid, forHTTPHeaderField: "X-FTL-SID")
      }
      let (data, response) = try await mockSession.data(for: request)
      guard let httpResponse = response as? HTTPURLResponse else {
        throw ServerError.unknown("Invalid response")
      }
      return (String(data: data, encoding: .utf8) ?? "", httpResponse)
    }
  }

  // MARK: - Happy path

  @Test("Login maps a TLS transport failure to tlsUntrusted")
  func loginTLSUntrusted() async {
    mockSession.handlers = [
      { _ in
        throw URLError(.serverCertificateUntrusted)
      }
    ]

    await #expect(throws: ServerError.tlsUntrusted(host: nil)) {
      _ = try await makeSession().authorizedRequest(Self.alwaysSucceed)
    }
  }

  @Test("Logs in once and reuses SID")
  func happyPathLogsInOnceAndReusesSid() async throws {
    mockSession.handlers = [
      { request in
        #expect(request.httpMethod == "POST")
        #expect(request.url?.path == "/api/auth")
        guard let response = makeHTTPResponse() else {
          throw ServerError.unknown("Failed to create response")
        }
        return (makeAuthResponse(), response)
      }
    ]

    let session = makeSession()

    let result1 = try await session.authorizedRequest(Self.alwaysSucceed)
    #expect(result1 == "test-sid")
    #expect(mockSession.requests.count == 1, "Should have logged in exactly once")

    let result2 = try await session.authorizedRequest(Self.alwaysSucceed)
    #expect(result2 == "test-sid")
    #expect(mockSession.requests.count == 1, "Should NOT have logged in again — SID reused")
  }

  // MARK: - 401 handling

  @Test("401 mid-session triggers relogin and retry")
  func test401MidSessionTriggersReloginAndRetry() async throws {
    mockSession.handlers = [
      // Login
      { request in
        #expect(request.httpMethod == "POST")
        #expect(request.url?.path == "/api/auth")
        guard let response = makeHTTPResponse() else {
          throw ServerError.unknown("Failed to create response")
        }
        return (makeAuthResponse(sid: "sid-1"), response)
      },
      // First API call — 401
      { _ in
        guard let response = makeHTTPResponse(statusCode: 401) else {
          throw ServerError.unknown("Failed to create response")
        }
        return (Data("Unauthorized".utf8), response)
      },
      // Re-login
      { request in
        #expect(request.httpMethod == "POST")
        #expect(request.url?.path == "/api/auth")
        guard let response = makeHTTPResponse() else {
          throw ServerError.unknown("Failed to create response")
        }
        return (makeAuthResponse(sid: "sid-2"), response)
      },
      // Second API call — OK
      { _ in
        guard let response = makeHTTPResponse() else {
          throw ServerError.unknown("Failed to create response")
        }
        return (Data("OK".utf8), response)
      }
    ]

    let operation: @Sendable (String) async throws -> (String, HTTPURLResponse) = { [mockSession] _ in
      let request = URLRequest(url: URL(string: "http://192.168.1.100/api/test")!)
      let (data, response) = try await mockSession.data(for: request)
      guard let httpResponse = response as? HTTPURLResponse else {
        throw ServerError.unknown("Invalid response")
      }
      return (String(data: data, encoding: .utf8) ?? "", httpResponse)
    }

    let session = makeSession()
    let result = try await session.authorizedRequest(operation)

    #expect(mockSession.requests.count == 4, "Should have made 4 requests")
    #expect(result == "OK")
  }

  @MainActor
  @Test("A second refresh cycle starts a new login")
  func secondRefreshCycleStartsNewLogin() async throws {
    var authCount = 0
    var sid2OperationCount = 0
    mockSession.asyncHandler = { request in
      if request.httpMethod == "POST" {
        authCount += 1
        return (makeAuthResponse(sid: "sid-\(authCount)"), try requireHTTPResponse())
      }
      switch request.value(forHTTPHeaderField: "X-FTL-SID") {
      case "sid-1":
        return (Data(), try requireHTTPResponse(statusCode: 401))
      case "sid-2":
        sid2OperationCount += 1
        // The first SID-2 call is the first request's retry; the second is a
        // fresh operation that must trigger the next refresh cycle.
        if sid2OperationCount == 1 {
          return (Data("first-retry".utf8), try requireHTTPResponse())
        }
        return (Data(), try requireHTTPResponse(statusCode: 401))
      case "sid-3":
        return (Data("second-retry".utf8), try requireHTTPResponse())
      default:
        throw ServerError.unknown("Unexpected SID in refresh cycle test")
      }
    }

    let session = makeSession()
    let operation = Self.makeOperation(session: mockSession)

    let firstResult = try await session.authorizedRequest(operation)
    #expect(firstResult == "first-retry")

    let secondResult = try await session.authorizedRequest(operation)
    #expect(secondResult == "second-retry")
    #expect(
      mockSession.requests.filter { $0.httpMethod == "POST" }.count == 3,
      "each refresh cycle must start a new login")
    #expect(
      mockSession.requests.last?.value(forHTTPHeaderField: "X-FTL-SID") == "sid-3",
      "the final retry must use the newest SID")
  }

  @Test("Persistent 401 after relogin throws reauthenticationFailed")
  func persistent401AfterReloginThrowsReauthenticationFailed() async throws {
    mockSession.handlers = [
      // Login
      { _ in
        guard let response = makeHTTPResponse() else {
          throw ServerError.unknown("Failed to create response")
        }
        return (makeAuthResponse(), response)
      },
      // API call — 401 (triggers relogin)
      { _ in
        guard let response = makeHTTPResponse(statusCode: 401) else {
          throw ServerError.unknown("Failed to create response")
        }
        return (Data("Unauthorized".utf8), response)
      },
      // Re-login
      { _ in
        guard let response = makeHTTPResponse() else {
          throw ServerError.unknown("Failed to create response")
        }
        return (makeAuthResponse(), response)
      },
      // Retry — 401 again
      { _ in
        guard let response = makeHTTPResponse(statusCode: 401) else {
          throw ServerError.unknown("Failed to create response")
        }
        return (Data("Unauthorized".utf8), response)
      }
    ]

    let session = makeSession()

    let operation: @Sendable (String) async throws -> (String, HTTPURLResponse) = { [mockSession] _ in
      let request = URLRequest(url: URL(string: "http://192.168.1.100/api/test")!)
      let (data, response) = try await mockSession.data(for: request)
      guard let httpResponse = response as? HTTPURLResponse else {
        throw ServerError.unknown("Invalid response")
      }
      return (String(data: data, encoding: .utf8) ?? "", httpResponse)
    }

    await #expect(throws: ServerError.reauthenticationFailed) {
      try await session.authorizedRequest(operation)
    }
  }

  // MARK: - Invalid credentials

  @Test("Invalid credentials throw")
  func invalidCredentialsThrows() async throws {
    mockSession.handlers = [
      { _ in
        guard let response = makeHTTPResponse(statusCode: 401) else {
          throw ServerError.unknown("Failed to create response")
        }
        return (Data(), response)
      }
    ]

    let session = makeSession()
    await #expect(throws: ServerError.invalidCredentials) {
      try await session.authorizedRequest(Self.alwaysSucceed)
    }
  }

  // MARK: - Rate limiting

  @Test("Rate limited throws")
  func rateLimitedThrows() async throws {
    mockSession.handlers = [
      { _ in
        guard let response = makeHTTPResponse(statusCode: 429) else {
          throw ServerError.unknown("Failed to create response")
        }
        return (Data(), response)
      }
    ]

    let session = makeSession()
    await #expect(throws: ServerError.rateLimited) {
      try await session.authorizedRequest(Self.alwaysSucceed)
    }
  }

  @Test("Session limit maps to sessionLimitReached")
  func sessionLimitMapsToSessionLimitReached() async throws {
    let cases: [(body: String, expected: ServerError)] = [
      (
        #"{"error":{"key":"api_seats_exceeded","message":"API seats exceeded","hint":"increase webserver.api.max_sessions"},"took":0.003}"#,
        .sessionLimitReached
      ),
      (
        #"{"error":{"key":"rate_limiting","message":"Rate-limiting login attempts","hint":null},"took":0.003}"#,
        .rateLimited
      ),
      ("", .rateLimited)
    ]

    for testCase in cases {
      let body = testCase.body
      mockSession.asyncHandler = { request in
        #expect(request.httpMethod == "POST")
        return (Data(body.utf8), try requireHTTPResponse(statusCode: 429))
      }

      let session = makeSession()
      await #expect(throws: testCase.expected) {
        try await session.authorizedRequest(Self.alwaysSucceed)
      }
    }
  }

  // MARK: - Password-less instances (empty credential)

  @Test("Empty credential: null SID response works without a session")
  func emptyCredentialNullSidResponseWorks() async throws {
    mockSession.handlers = [
      // POST /api/auth with an empty password -> FTL EMPTYPASS response (sid: null)
      { request in
        #expect(request.httpMethod == "POST")
        #expect(request.url?.path == "/api/auth")
        let body = request.httpBody.flatMap { String(data: $0, encoding: .utf8) }
        #expect(body == #"{"password":""}"#)
        guard let response = makeHTTPResponse() else {
          throw ServerError.unknown("Failed to create response")
        }
        let emptypassBody = #"{"session":{"valid":true,"sid":null,"validity":-1,"message":"no password set"}}"#
        return (Data(emptypassBody.utf8), response)
      }
    ]

    let session = makeSession(credential: "")
    let result = try await session.authorizedRequest { sid in
      #expect(sid.isEmpty, "operation must receive an empty SID for password-less servers")
      guard let response = makeHTTPResponse() else {
        throw ServerError.unknown("Failed to create response")
      }
      return (sid, response)
    }
    #expect(result.isEmpty)
    #expect(mockSession.requests.count == 1, "exactly one login POST, no session reuse loop")

    // Subsequent requests must not re-login: password-less state is cached.
    _ = try await session.authorizedRequest(Self.alwaysSucceed)
    #expect(mockSession.requests.count == 1, "password-less servers must not re-POST /api/auth")
  }

  @Test("Junk password on a password-less instance is treated as password-less")
  func junkPasswordOnPasswordlessInstanceIsPasswordless() async throws {
    mockSession.handlers = [
      { request in
        #expect(request.httpMethod == "POST")
        let body = request.httpBody.flatMap { String(data: $0, encoding: .utf8) }
        #expect(body == #"{"password":"junk"}"#)
        guard let response = makeHTTPResponse() else {
          throw ServerError.unknown("Failed to create response")
        }
        // FTL accepts the request but reports NO_PASSWORD_SET: 200, sid null.
        let emptypassBody = #"{"session":{"valid":true,"sid":null,"validity":-1,"message":"password incorrect"}}"#
        return (Data(emptypassBody.utf8), response)
      }
    ]

    let session = makeSession(credential: "junk")
    let result = try await session.authorizedRequest { sid in
      #expect(sid.isEmpty)
      guard let response = makeHTTPResponse() else {
        throw ServerError.unknown("Failed to create response")
      }
      return (sid, response)
    }
    #expect(result.isEmpty)
    #expect(await session.isPasswordless == true, "200 with null SID must be treated as password-less")

    _ = try await session.authorizedRequest(Self.alwaysSucceed)
    #expect(mockSession.requests.count == 1, "no re-login for password-less servers")
  }

  @Test("Empty credential on a password-protected instance throws invalidCredentials")
  func emptyCredentialOnProtectedInstanceThrows() async throws {
    mockSession.handlers = [
      { _ in
        guard let response = makeHTTPResponse(statusCode: 401) else {
          throw ServerError.unknown("Failed to create response")
        }
        return (Data(), response)
      }
    ]

    let session = makeSession(credential: "")
    await #expect(throws: ServerError.invalidCredentials) {
      try await session.authorizedRequest(Self.alwaysSucceed)
    }
  }

  // MARK: - Close

  @Test("Close is final")
  func closeIsFinal() async throws {
    mockSession.asyncHandler = { request in
      if request.httpMethod == "POST" {
        return (makeAuthResponse(sid: "sid-1"), try requireHTTPResponse())
      }
      if request.httpMethod == "DELETE" {
        return (Data(), try requireHTTPResponse(statusCode: 204))
      }
      throw ServerError.unknown("Unexpected request in close test")
    }

    let session = makeSession()

    _ = try await session.authorizedRequest(Self.alwaysSucceed)
    #expect(mockSession.requests.filter { $0.httpMethod == "POST" }.count == 1)

    await session.close()

    let deletes = mockSession.requests.filter { $0.httpMethod == "DELETE" }
    #expect(deletes.count == 1)
    #expect(deletes.first?.value(forHTTPHeaderField: "X-FTL-SID") == "sid-1")

    await #expect(throws: CancellationError.self) {
      try await session.authorizedRequest(Self.alwaysSucceed)
    }
    #expect(
      mockSession.requests.filter { $0.httpMethod == "POST" }.count == 1,
      "a closed session must not log in again")
  }

  // MARK: - Lazy login

  @Test("First request logs in lazily")
  func firstRequestLogsInLazily() async throws {
    mockSession.handlers = [
      { request in
        #expect(request.httpMethod == "POST")
        #expect(request.url?.path == "/api/auth")
        guard let response = makeHTTPResponse() else {
          throw ServerError.unknown("Failed to create response")
        }
        return (makeAuthResponse(), response)
      }
    ]

    let session = makeSession()
    #expect(mockSession.requests.isEmpty, "constructing a provider must not log in")

    let first = try await session.authorizedRequest(Self.alwaysSucceed)
    #expect(first == "test-sid")
    #expect(mockSession.requests.filter { $0.httpMethod == "POST" }.count == 1)

    let second = try await session.authorizedRequest(Self.alwaysSucceed)
    #expect(second == "test-sid")
    #expect(mockSession.requests.filter { $0.httpMethod == "POST" }.count == 1)
  }

  @MainActor
  @Test("A failed login clears the task so the next call logs in again")
  func failedLoginClearsLoginTaskForRetry() async throws {
    var loginCount = 0
    mockSession.asyncHandler = { request in
      #expect(request.httpMethod == "POST")
      #expect(request.url?.path == "/api/auth")
      loginCount += 1
      if loginCount == 1 {
        throw URLError(.timedOut)
      }
      return (makeAuthResponse(sid: "sid-1"), try requireHTTPResponse())
    }

    let session = makeSession()

    let loginError = await #expect(throws: ServerError.self) {
      try await session.authorizedRequest(Self.alwaysSucceed)
    }
    guard let loginError, case .network = loginError else {
      Issue.record("expected ServerError.network, got \(String(describing: loginError))")
      return
    }

    let result = try await session.authorizedRequest(Self.alwaysSucceed)
    #expect(result == "sid-1")
    #expect(
      mockSession.requests.filter { $0.httpMethod == "POST" }.count == 2,
      "a failed login must not be reused — the next call must POST again")
  }

  // MARK: - Session hardening

  @MainActor
  @Test("Concurrent stale 401s trigger one re-login")
  func concurrentStale401sTriggerOneRelogin() async throws {
    let operationGate = CallGate()
    let refreshGate = CallGate()
    var authCount = 0
    var sid1OperationCount = 0
    mockSession.asyncHandler = { request in
      if request.httpMethod == "POST" {
        authCount += 1
        if authCount == 1 {
          return (makeAuthResponse(sid: "sid-1"), try requireHTTPResponse())
        }
        await refreshGate.wait()
        return (makeAuthResponse(sid: "sid-2"), try requireHTTPResponse())
      }
      if request.httpMethod == "DELETE" {
        return (Data(), try requireHTTPResponse(statusCode: 204))
      }
      switch request.value(forHTTPHeaderField: "X-FTL-SID") {
      case "sid-1":
        sid1OperationCount += 1
        // Only the first three SID-1 operations hold. A wrong-SID retry must
        // fail its assertions instead of waiting on a gate that never opens.
        if sid1OperationCount <= 3 {
          await operationGate.wait()
        }
        return (Data(), try requireHTTPResponse(statusCode: 401))
      case "sid-2":
        return (Data("OK".utf8), try requireHTTPResponse())
      default:
        throw ServerError.unknown("Unexpected SID in concurrent 401 test")
      }
    }

    let session = makeSession()
    let operation = Self.makeOperation(session: mockSession)
    async let first = session.authorizedRequest(operation)
    async let second = session.authorizedRequest(operation)
    async let third = session.authorizedRequest(operation)

    // All three operations must be holding with SID-1 before any gets its 401.
    await waitUntil { operationGate.waitingCount == 3 }
    #expect(
      mockSession.requests.filter { $0.value(forHTTPHeaderField: "X-FTL-SID") == "sid-1" }.count == 3)
    operationGate.releaseAll()

    // The first 401 re-logs in; the other callers must join that same POST.
    await waitUntil { refreshGate.waitingCount == 1 }
    await settle()
    #expect(
      mockSession.requests.filter { $0.httpMethod == "POST" }.count == 2,
      "three stale 401s must trigger exactly one extra login")
    refreshGate.releaseAll()

    let results = try await (first, second, third)
    #expect(results.0 == "OK")
    #expect(results.1 == "OK")
    #expect(results.2 == "OK")

    #expect(
      mockSession.requests.filter { $0.value(forHTTPHeaderField: "X-FTL-SID") == "sid-1" }.count == 3,
      "all three initial operations must use SID-1")
    #expect(
      mockSession.requests.filter { $0.value(forHTTPHeaderField: "X-FTL-SID") == "sid-2" }.count == 3,
      "every retry must carry the refreshed SID")
    #expect(mockSession.requests.filter { $0.httpMethod == "POST" }.count == 2)
  }

  @MainActor
  @Test("A late 401 for an old generation reuses the current session")
  func late401ForOldGenerationReusesCurrentSession() async throws {
    let firstCallGate = CallGate()
    var authCount = 0
    var operationCount = 0
    mockSession.asyncHandler = { request in
      if request.httpMethod == "POST" {
        authCount += 1
        let sid = authCount == 1 ? "sid-1" : "sid-2"
        return (makeAuthResponse(sid: sid), try requireHTTPResponse())
      }
      if request.httpMethod == "DELETE" {
        return (Data(), try requireHTTPResponse(statusCode: 204))
      }
      if request.value(forHTTPHeaderField: "X-FTL-SID") == "sid-2" {
        return (Data("OK".utf8), try requireHTTPResponse())
      }
      operationCount += 1
      if operationCount == 1 {
        await firstCallGate.wait()
      }
      return (Data(), try requireHTTPResponse(statusCode: 401))
    }

    let session = makeSession()
    let operation = Self.makeOperation(session: mockSession)

    let first = Task { try await session.authorizedRequest(operation) }
    await waitUntil { firstCallGate.waitingCount == 1 }

    let second = Task { try await session.authorizedRequest(operation) }
    let secondResult = try await second.value
    #expect(secondResult == "OK")
    #expect(mockSession.requests.filter { $0.httpMethod == "POST" }.count == 2)

    firstCallGate.releaseFirst()
    let firstResult = try await first.value
    #expect(firstResult == "OK")

    #expect(
      mockSession.requests.filter { $0.httpMethod == "POST" }.count == 2,
      "a late 401 from an old generation must not log in again")

    let retries = mockSession.requests.filter {
      $0.httpMethod != "POST" && $0.httpMethod != "DELETE"
        && $0.value(forHTTPHeaderField: "X-FTL-SID") == "sid-2"
    }
    #expect(retries.count == 2)
  }

  @MainActor
  @Test("A late 401 joins an in-flight refresh instead of retrying with the rejected SID")
  func late401JoinsInFlightRefresh() async throws {
    let firstOperationGate = CallGate()
    let refreshGate = CallGate()
    var authCount = 0
    var sid1OperationCount = 0
    var sid2OperationCount = 0
    mockSession.asyncHandler = { request in
      if request.httpMethod == "POST" {
        authCount += 1
        switch authCount {
        case 1:
          return (makeAuthResponse(sid: "sid-1"), try requireHTTPResponse())
        case 2:
          return (makeAuthResponse(sid: "sid-2"), try requireHTTPResponse())
        default:
          await refreshGate.wait()
          return (makeAuthResponse(sid: "sid-3"), try requireHTTPResponse())
        }
      }
      switch request.value(forHTTPHeaderField: "X-FTL-SID") {
      case "sid-1":
        sid1OperationCount += 1
        if sid1OperationCount == 1 {
          await firstOperationGate.wait()
        }
        return (Data(), try requireHTTPResponse(statusCode: 401))
      case "sid-2":
        sid2OperationCount += 1
        if sid2OperationCount == 1 {
          return (Data("sid-2".utf8), try requireHTTPResponse())
        }
        return (Data(), try requireHTTPResponse(statusCode: 401))
      case "sid-3":
        return (Data("sid-3".utf8), try requireHTTPResponse())
      default:
        throw ServerError.unknown("Unexpected SID in late 401 join test")
      }
    }

    let session = makeSession()
    let operation = Self.makeOperation(session: mockSession)

    // A holds SID-1 while B's 401 refreshes the session to SID-2.
    let firstRequest = Task { try await session.authorizedRequest(operation) }
    await waitUntil { firstOperationGate.waitingCount == 1 }
    let secondRequest = Task { try await session.authorizedRequest(operation) }
    let secondResult = try await secondRequest.value
    #expect(secondResult == "sid-2")

    // C's 401 on SID-2 starts a second refresh, which stays in flight.
    let thirdRequest = Task { try await session.authorizedRequest(operation) }
    await waitUntil { refreshGate.waitingCount == 1 }

    // A's 401 arrives while that refresh is still in flight.
    firstOperationGate.releaseFirst()
    await settle()
    #expect(
      mockSession.requests.filter { $0.value(forHTTPHeaderField: "X-FTL-SID") == "sid-2" }.count == 2,
      "A must not retry with the SID that was just rejected")
    #expect(
      mockSession.requests.filter { $0.httpMethod == "POST" }.count == 3,
      "joining an in-flight refresh must not start another login")

    refreshGate.releaseAll()
    let firstResult = try await firstRequest.value
    let thirdResult = try await thirdRequest.value
    #expect(firstResult == "sid-3", "A must retry with the SID from the joined refresh")
    #expect(thirdResult == "sid-3")
    #expect(
      mockSession.requests.filter { $0.value(forHTTPHeaderField: "X-FTL-SID") == "sid-3" }.count == 2,
      "both retries must carry the newest SID")
  }

  @MainActor
  @Test("Closing during an in-flight login deletes that session")
  func closeDuringInFlightLoginDeletesThatSession() async throws {
    let loginGate = CallGate()
    var loginCount = 0
    mockSession.asyncHandler = { request in
      if request.httpMethod == "POST" {
        loginCount += 1
        if loginCount == 1 {
          await loginGate.wait()
        }
        return (makeAuthResponse(sid: "sid-1"), try requireHTTPResponse())
      }
      if request.httpMethod == "DELETE" {
        return (Data(), try requireHTTPResponse(statusCode: 204))
      }
      throw ServerError.unknown("Unexpected request during in-flight login")
    }

    let session = makeSession()
    let waiter = Task { try await session.authorizedRequest(Self.alwaysSucceed) }
    await waitUntil { loginGate.waitingCount == 1 }

    let closeReturned = CompletionFlag()
    let closeTask = Task { @MainActor in
      await session.close()
      closeReturned.isSet = true
    }
    await waitUntil { closeReturned.isSet }
    #expect(closeReturned.isSet, "close must not wait for the in-flight login")
    #expect(loginGate.waitingCount == 1, "the login must still be in flight")

    loginGate.releaseFirst()
    await closeTask.value
    await waitUntil { mockSession.requests.contains { $0.httpMethod == "DELETE" } }

    let deletes = mockSession.requests.filter { $0.httpMethod == "DELETE" }
    #expect(deletes.count == 1, "the late login must delete its own session")
    #expect(deletes.first?.value(forHTTPHeaderField: "X-FTL-SID") == "sid-1")

    await #expect(throws: CancellationError.self) { try await waiter.value }

    let requestCount = mockSession.requests.count
    await #expect(throws: CancellationError.self) {
      try await session.authorizedRequest(Self.alwaysSucceed)
    }
    #expect(mockSession.requests.count == requestCount, "a closed session must send nothing")
  }

  @MainActor
  @Test("Closing during a re-login deletes both sessions")
  func closeDuringReloginDeletesBothSessions() async throws {
    let reloginGate = CallGate()
    var authCount = 0
    mockSession.asyncHandler = { request in
      if request.httpMethod == "POST" {
        authCount += 1
        if authCount == 1 {
          return (makeAuthResponse(sid: "sid-1"), try requireHTTPResponse())
        }
        await reloginGate.wait()
        return (makeAuthResponse(sid: "sid-2"), try requireHTTPResponse())
      }
      if request.httpMethod == "DELETE" {
        return (Data(), try requireHTTPResponse(statusCode: 204))
      }
      switch request.value(forHTTPHeaderField: "X-FTL-SID") {
      case "sid-1":
        return (Data(), try requireHTTPResponse(statusCode: 401))
      default:
        throw ServerError.unknown("Unexpected SID in close-during-relogin test")
      }
    }

    let session = makeSession()
    let call = Task { try await session.authorizedRequest(Self.makeOperation(session: mockSession)) }
    await waitUntil { reloginGate.waitingCount == 1 }

    let closeReturned = CompletionFlag()
    let closeTask = Task { @MainActor in
      await session.close()
      closeReturned.isSet = true
    }
    await waitUntil { closeReturned.isSet }
    #expect(closeReturned.isSet, "close must not wait for the in-flight re-login")

    reloginGate.releaseFirst()
    await closeTask.value

    await waitUntil { mockSession.requests.filter { $0.httpMethod == "DELETE" }.count == 2 }
    let deletes = mockSession.requests.filter { $0.httpMethod == "DELETE" }
    #expect(deletes.count == 2)
    #expect(
      Set(deletes.compactMap { $0.value(forHTTPHeaderField: "X-FTL-SID") }) == ["sid-1", "sid-2"],
      "close and the late publish must delete their own sessions")
    for sid in ["sid-1", "sid-2"] {
      #expect(
        deletes.filter { $0.value(forHTTPHeaderField: "X-FTL-SID") == sid }.count == 1,
        "\(sid) must be deleted exactly once")
    }

    await #expect(throws: CancellationError.self) { try await call.value }
    #expect(mockSession.requests.filter { $0.httpMethod == "POST" }.count == 2)
  }

  @MainActor
  @Test("close invalidates the transport once without a login")
  func closeInvalidatesTransportOnceWithoutLogin() async throws {
    mockSession.asyncHandler = { request in
      if request.httpMethod == "POST" {
        return (makeAuthResponse(sid: "sid-1"), try requireHTTPResponse())
      }
      if request.httpMethod == "DELETE" {
        return (Data(), try requireHTTPResponse(statusCode: 204))
      }
      throw ServerError.unknown("Unexpected request in close transport test")
    }

    let session = makeSession()
    _ = try await session.authorizedRequest(Self.alwaysSucceed)
    await session.close()

    #expect(mockSession.requests.filter { $0.httpMethod == "DELETE" }.count == 1)
    #expect(mockSession.invalidateAndCancelCallCount == 1)
    #expect(
      mockSession.events == ["POST", "DELETE", "invalidate"],
      "the current SID's DELETE must finish before the transport is invalidated")

    let idleSession = MockURLSession()
    let idle = AuthV6SessionProvider(
      host: host, password: "test-password", urlSession: idleSession)
    await idle.close()
    #expect(idleSession.requests.isEmpty, "closing an idle provider must send nothing")
    #expect(idleSession.invalidateAndCancelCallCount == 1)
  }

  @MainActor
  @Test("close invalidates the transport only after the late login DELETE")
  func closeInvalidatesTransportOnlyAfterLateLoginDelete() async throws {
    let loginGate = CallGate()
    let deleteGate = CallGate()
    mockSession.asyncHandler = { request in
      if request.httpMethod == "POST" {
        await loginGate.wait()
        return (makeAuthResponse(sid: "sid-1"), try requireHTTPResponse())
      }
      if request.httpMethod == "DELETE" {
        await deleteGate.wait()
        return (Data(), try requireHTTPResponse(statusCode: 204))
      }
      throw ServerError.unknown("Unexpected request in late login close test")
    }

    let session = makeSession()
    let waiter = Task { try await session.authorizedRequest(Self.alwaysSucceed) }
    await waitUntil { loginGate.waitingCount == 1 }

    let closeReturned = CompletionFlag()
    let closeTask = Task { @MainActor in
      await session.close()
      closeReturned.isSet = true
    }
    await waitUntil { closeReturned.isSet }
    #expect(closeReturned.isSet, "close must not wait for the in-flight login")
    #expect(
      mockSession.invalidateAndCancelCallCount == 0,
      "the transport must stay alive while the login is pending")

    loginGate.releaseFirst()
    if closeReturned.isSet { await closeTask.value }

    await waitUntil { deleteGate.waitingCount == 1 }
    await settle()
    #expect(
      mockSession.invalidateAndCancelCallCount == 0,
      "the transport must stay alive while the late DELETE is pending")
    #expect(
      mockSession.events == ["POST"],
      "the DELETE event must not be recorded before its response completes")

    deleteGate.releaseAll()
    await waitUntil { mockSession.invalidateAndCancelCallCount == 1 }
    let deletes = mockSession.requests.filter { $0.httpMethod == "DELETE" }
    #expect(deletes.count == 1, "the late login must delete its own session")
    #expect(deletes.first?.value(forHTTPHeaderField: "X-FTL-SID") == "sid-1")
    #expect(
      mockSession.events == ["POST", "DELETE", "invalidate"],
      "the late DELETE must complete before the transport is invalidated")

    await #expect(throws: CancellationError.self) { try await waiter.value }
  }

  @MainActor
  @Test("double close invalidates the transport once")
  func doubleCloseInvalidatesOnce() async throws {
    mockSession.asyncHandler = { request in
      if request.httpMethod == "POST" {
        return (makeAuthResponse(sid: "sid-1"), try requireHTTPResponse())
      }
      #expect(request.httpMethod == "DELETE")
      return (Data(), try requireHTTPResponse(statusCode: 204))
    }

    let sequential = makeSession()
    _ = try await sequential.authorizedRequest(Self.alwaysSucceed)
    await sequential.close()
    await sequential.close()
    #expect(mockSession.requests.filter { $0.httpMethod == "DELETE" }.count == 1)
    #expect(mockSession.invalidateAndCancelCallCount == 1)

    let deleteGate = CallGate()
    mockSession.asyncHandler = { request in
      if request.httpMethod == "POST" {
        return (makeAuthResponse(sid: "sid-2"), try requireHTTPResponse())
      }
      #expect(request.httpMethod == "DELETE")
      await deleteGate.wait()
      return (Data(), try requireHTTPResponse(statusCode: 204))
    }

    let deletesBefore = mockSession.requests.filter { $0.httpMethod == "DELETE" }.count
    let concurrent = makeSession()
    _ = try await concurrent.authorizedRequest(Self.alwaysSucceed)

    async let firstClose: Void = concurrent.close()
    async let secondClose: Void = concurrent.close()
    await waitUntil { mockSession.requests.filter { $0.httpMethod == "DELETE" }.count > deletesBefore }
    await settle()
    #expect(
      mockSession.requests.filter { $0.httpMethod == "DELETE" }.count == deletesBefore + 1,
      "a second close must not send a second DELETE")
    #expect(
      mockSession.invalidateAndCancelCallCount == 1,
      "the transport must stay alive until the first close's DELETE finishes")

    deleteGate.releaseAll()
    _ = await (firstClose, secondClose)
    await waitUntil { mockSession.invalidateAndCancelCallCount == 2 }
    #expect(mockSession.invalidateAndCancelCallCount == 2)
  }

  @MainActor
  @Test("a failed late login still invalidates the transport")
  func failedLateLoginStillInvalidates() async throws {
    let loginGate = CallGate()
    mockSession.asyncHandler = { request in
      #expect(request.httpMethod == "POST")
      await loginGate.wait()
      throw URLError(.timedOut)
    }

    let session = makeSession()
    let waiter = Task { try await session.authorizedRequest(Self.alwaysSucceed) }
    await waitUntil { loginGate.waitingCount == 1 }

    let closeReturned = CompletionFlag()
    let closeTask = Task { @MainActor in
      await session.close()
      closeReturned.isSet = true
    }
    await waitUntil { closeReturned.isSet }
    #expect(closeReturned.isSet, "close must not wait for the in-flight login")
    #expect(mockSession.invalidateAndCancelCallCount == 0)

    loginGate.releaseFirst()
    if closeReturned.isSet { await closeTask.value }

    await waitUntil { mockSession.invalidateAndCancelCallCount == 1 }
    #expect(mockSession.invalidateAndCancelCallCount == 1)
    #expect(mockSession.requests.filter { $0.httpMethod == "DELETE" }.isEmpty)
    _ = try? await waiter.value
  }

  @Test("Calls after close throw CancellationError")
  func callsAfterCloseThrowCancellation() async throws {
    let session = makeSession()
    await session.close()

    await #expect(throws: CancellationError.self) {
      try await session.authorizedRequest(Self.alwaysSucceed)
    }
    #expect(mockSession.requests.isEmpty)
  }

  @MainActor
  @Test("A 401 after close does not re-login")
  func inFlight401AfterCloseDoesNotRelogin() async throws {
    let operationGate = CallGate()
    var operationCount = 0
    mockSession.asyncHandler = { request in
      if request.httpMethod == "POST" {
        return (makeAuthResponse(sid: "sid-1"), try requireHTTPResponse())
      }
      if request.httpMethod == "DELETE" {
        return (Data(), try requireHTTPResponse(statusCode: 204))
      }
      operationCount += 1
      if operationCount == 1 {
        await operationGate.wait()
      }
      return (Data(), try requireHTTPResponse(statusCode: 401))
    }

    let session = makeSession()
    _ = try await session.authorizedRequest(Self.alwaysSucceed)

    let call = Task { try await session.authorizedRequest(Self.makeOperation(session: mockSession)) }
    await waitUntil { operationGate.waitingCount == 1 }

    let closeReturned = CompletionFlag()
    let closeTask = Task { @MainActor in
      await session.close()
      closeReturned.isSet = true
    }
    await waitUntil { closeReturned.isSet }
    #expect(closeReturned.isSet, "close must not wait for the in-flight operation")
    #expect(operationGate.waitingCount == 1, "the operation must still be in flight")

    operationGate.releaseFirst()
    await closeTask.value
    await #expect(throws: CancellationError.self) { try await call.value }
    #expect(
      mockSession.requests.filter { $0.httpMethod == "POST" }.count == 1,
      "a 401 after close must not start another login")
  }

  @MainActor
  @Test("A retry 401 after close throws CancellationError")
  func retry401AfterCloseThrowsCancellation() async throws {
    let retryGate = CallGate()
    var authCount = 0
    mockSession.asyncHandler = { request in
      if request.httpMethod == "POST" {
        authCount += 1
        let sid = authCount == 1 ? "sid-1" : "sid-2"
        return (makeAuthResponse(sid: sid), try requireHTTPResponse())
      }
      if request.httpMethod == "DELETE" {
        return (Data(), try requireHTTPResponse(statusCode: 204))
      }
      switch request.value(forHTTPHeaderField: "X-FTL-SID") {
      case "sid-1":
        return (Data(), try requireHTTPResponse(statusCode: 401))
      case "sid-2":
        await retryGate.wait()
        return (Data(), try requireHTTPResponse(statusCode: 401))
      default:
        throw ServerError.unknown("Unexpected SID in retry-after-close test")
      }
    }

    let session = makeSession()
    let call = Task { try await session.authorizedRequest(Self.makeOperation(session: mockSession)) }
    await waitUntil { retryGate.waitingCount == 1 }

    let closeReturned = CompletionFlag()
    let closeTask = Task { @MainActor in
      await session.close()
      closeReturned.isSet = true
    }
    await waitUntil { closeReturned.isSet }
    #expect(closeReturned.isSet, "close must not wait for the retry")

    retryGate.releaseFirst()
    if closeReturned.isSet { await closeTask.value }

    await #expect(throws: CancellationError.self) { try await call.value }
    #expect(
      mockSession.requests.filter { $0.httpMethod == "POST" }.count == 2,
      "a retry 401 after close must not start another login")
    #expect(mockSession.requests.filter { $0.httpMethod == "DELETE" }.count == 1)
  }

  @MainActor
  @Test("A successful in-flight call after close returns its result")
  func inFlightSuccessAfterCloseReturnsResult() async throws {
    let operationGate = CallGate()
    var operationCount = 0
    mockSession.asyncHandler = { request in
      if request.httpMethod == "POST" {
        return (makeAuthResponse(sid: "sid-1"), try requireHTTPResponse())
      }
      if request.httpMethod == "DELETE" {
        return (Data(), try requireHTTPResponse(statusCode: 204))
      }
      operationCount += 1
      if operationCount == 1 {
        await operationGate.wait()
      }
      return (Data("OK".utf8), try requireHTTPResponse())
    }

    let session = makeSession()
    _ = try await session.authorizedRequest(Self.alwaysSucceed)

    let call = Task { try await session.authorizedRequest(Self.makeOperation(session: mockSession)) }
    await waitUntil { operationGate.waitingCount == 1 }

    let closeReturned = CompletionFlag()
    let closeTask = Task { @MainActor in
      await session.close()
      closeReturned.isSet = true
    }
    await waitUntil { closeReturned.isSet }
    #expect(closeReturned.isSet, "close must not wait for the in-flight call")

    operationGate.releaseFirst()
    await closeTask.value
    let result = try await call.value
    #expect(result == "OK")
    #expect(mockSession.requests.filter { $0.httpMethod == "POST" }.count == 1)
  }

  @MainActor
  @Test("A cancelled waiter does not cancel the shared login")
  func cancelledWaiterDoesNotCancelSharedLogin() async throws {
    let loginGate = CallGate()
    mockSession.asyncHandler = { request in
      if request.httpMethod == "POST" {
        await loginGate.wait()
        if Task.isCancelled { throw CancellationError() }
        return (makeAuthResponse(sid: "sid-1"), try requireHTTPResponse())
      }
      return (Data("OK".utf8), try requireHTTPResponse())
    }

    let session = makeSession()
    let operation: @Sendable (String) async throws -> (String, HTTPURLResponse) = { sid in
      guard let response = makeHTTPResponse() else {
        throw ServerError.unknown("Failed to create test response")
      }
      return (sid, response)
    }
    let first = Task { try await session.authorizedRequest(operation) }
    await waitUntil { loginGate.waitingCount == 1 }
    let second = Task { try await session.authorizedRequest(operation) }
    await settle()

    first.cancel()
    loginGate.releaseFirst()

    let secondResult = try await second.value
    #expect(secondResult == "sid-1", "the non-cancelled waiter must receive the shared session")
    #expect(mockSession.requests.filter { $0.httpMethod == "POST" }.count == 1)
    _ = try? await first.value
  }

  @MainActor
  @Test("A failed login after close throws CancellationError")
  func failedLoginAfterCloseThrowsCancellation() async throws {
    let loginGate = CallGate()
    var loginCount = 0
    mockSession.asyncHandler = { request in
      #expect(request.httpMethod == "POST")
      loginCount += 1
      if loginCount == 1 {
        await loginGate.wait()
      }
      return (Data(), try requireHTTPResponse(statusCode: 401))
    }

    let session = makeSession()
    let waiter = Task { try await session.authorizedRequest(Self.alwaysSucceed) }
    await waitUntil { loginGate.waitingCount == 1 }

    let closeReturned = CompletionFlag()
    let closeTask = Task { @MainActor in
      await session.close()
      closeReturned.isSet = true
    }
    await waitUntil { closeReturned.isSet }
    #expect(closeReturned.isSet, "close must not wait for the in-flight login")
    loginGate.releaseFirst()
    await closeTask.value

    await #expect(throws: CancellationError.self) { try await waiter.value }
    #expect(mockSession.requests.filter { $0.httpMethod == "DELETE" }.isEmpty)
  }

  @Test("isPasswordless stays readable after close")
  func isPasswordlessReadableAfterClose() async throws {
    mockSession.asyncHandler = { request in
      #expect(request.httpMethod == "POST")
      return (makeEmptyPassResponse(), try requireHTTPResponse())
    }

    let session = makeSession(credential: "")
    _ = try await session.authorizedRequest(Self.alwaysSucceed)
    #expect(await session.isPasswordless == true)

    await session.close()
    #expect(await session.isPasswordless == true)
    #expect(mockSession.requests.filter { $0.httpMethod == "DELETE" }.isEmpty)
  }

  @MainActor
  @Test("Double close sends one DELETE")
  func doubleCloseSendsOneDelete() async throws {
    mockSession.asyncHandler = { request in
      if request.httpMethod == "POST" {
        return (makeAuthResponse(sid: "sid-1"), try requireHTTPResponse())
      }
      #expect(request.httpMethod == "DELETE")
      return (Data(), try requireHTTPResponse(statusCode: 204))
    }

    let sequential = makeSession()
    _ = try await sequential.authorizedRequest(Self.alwaysSucceed)
    await sequential.close()
    await sequential.close()
    #expect(mockSession.requests.filter { $0.httpMethod == "DELETE" }.count == 1)

    let deleteGate = CallGate()
    mockSession.asyncHandler = { request in
      if request.httpMethod == "POST" {
        return (makeAuthResponse(sid: "sid-2"), try requireHTTPResponse())
      }
      #expect(request.httpMethod == "DELETE")
      await deleteGate.wait()
      return (Data(), try requireHTTPResponse(statusCode: 204))
    }

    let deletesBefore = mockSession.requests.filter { $0.httpMethod == "DELETE" }.count
    let concurrent = makeSession()
    _ = try await concurrent.authorizedRequest(Self.alwaysSucceed)

    async let firstClose: Void = concurrent.close()
    async let secondClose: Void = concurrent.close()
    await waitUntil { mockSession.requests.filter { $0.httpMethod == "DELETE" }.count > deletesBefore }
    await settle()
    #expect(
      mockSession.requests.filter { $0.httpMethod == "DELETE" }.count == deletesBefore + 1,
      "a second close must not send a second DELETE")

    deleteGate.releaseAll()
    _ = await (firstClose, secondClose)
    #expect(mockSession.requests.filter { $0.httpMethod == "DELETE" }.count == deletesBefore + 1)
  }

  @Test("A SID login clears passwordless")
  func sidLoginClearsPasswordless() async throws {
    var authCount = 0
    mockSession.asyncHandler = { request in
      if request.httpMethod == "POST" {
        authCount += 1
        if authCount == 1 {
          return (makeEmptyPassResponse(), try requireHTTPResponse())
        }
        return (makeAuthResponse(sid: "sid-2"), try requireHTTPResponse())
      }
      if request.value(forHTTPHeaderField: "X-FTL-SID") == "sid-2" {
        return (Data("OK".utf8), try requireHTTPResponse())
      }
      return (Data(), try requireHTTPResponse(statusCode: 401))
    }

    let session = makeSession(credential: "")
    let result = try await session.authorizedRequest(Self.makeOperation(session: mockSession))

    #expect(result == "OK")
    #expect(await session.isPasswordless == false, "a SID login must clear passwordless")
    #expect(mockSession.requests.filter { $0.httpMethod == "POST" }.count == 2)
  }

  @Test("A passwordless 401 still throws without a retry")
  func passwordless401StillThrowsWithoutRetry() async throws {
    mockSession.asyncHandler = { request in
      if request.httpMethod == "POST" {
        return (makeEmptyPassResponse(), try requireHTTPResponse())
      }
      return (Data(), try requireHTTPResponse(statusCode: 401))
    }

    let session = makeSession(credential: "")
    await #expect(throws: ServerError.reauthenticationFailed) {
      try await session.authorizedRequest(Self.makeOperation(session: mockSession))
    }
    #expect(mockSession.requests.filter { $0.httpMethod == "POST" }.count == 2)
    #expect(
      mockSession.requests.filter { $0.httpMethod != "POST" }.count == 1,
      "the operation must run once")
  }

  // MARK: - Non-401 propagation

  @Test("Non-401 status codes propagate without triggering relogin", arguments: [403, 404, 418, 429, 500, 502])
  func non401StatusCodesPropagateWithoutRelogin(statusCode: Int) async throws {
    mockSession.handlers = [
      { request in
        #expect(request.httpMethod == "POST")
        #expect(request.url?.path == "/api/auth")
        guard let response = makeHTTPResponse() else {
          throw ServerError.unknown("Failed to create test response")
        }
        return (makeAuthResponse(), response)
      },
      { _ in
        guard let response = makeHTTPResponse(statusCode: statusCode) else {
          throw ServerError.unknown("Failed to create test response")
        }
        return (Data("body-\(statusCode)".utf8), response)
      }
    ]

    let session = makeSession()

    let result = try await session.authorizedRequest { [mockSession] _ in
      let request = URLRequest(url: URL(string: "http://192.168.1.100/api/test")!)
      let (data, response) = try await mockSession.data(for: request)
      guard let httpResponse = response as? HTTPURLResponse else {
        throw ServerError.unknown("Invalid response")
      }
      return (String(data: data, encoding: .utf8) ?? "", httpResponse)
    }

    #expect(result == "body-\(statusCode)")
    #expect(mockSession.requests.count == 2, "Should have made exactly 2 requests: login + operation, with no retry")
  }

  // MARK: - 2xx propagation

  @Test("2xx status codes propagate without triggering relogin", arguments: [200, 201, 204])
  func successStatusCodesPropagateWithoutRelogin(statusCode: Int) async throws {
    mockSession.handlers = [
      { request in
        #expect(request.httpMethod == "POST")
        #expect(request.url?.path == "/api/auth")
        guard let response = makeHTTPResponse() else {
          throw ServerError.unknown("Failed to create test response")
        }
        return (makeAuthResponse(), response)
      },
      { _ in
        guard let response = makeHTTPResponse(statusCode: statusCode) else {
          throw ServerError.unknown("Failed to create test response")
        }
        return (Data("body-\(statusCode)".utf8), response)
      }
    ]

    let session = makeSession()

    let result = try await session.authorizedRequest { [mockSession] _ in
      let request = URLRequest(url: URL(string: "http://192.168.1.100/api/test")!)
      let (data, response) = try await mockSession.data(for: request)
      guard let httpResponse = response as? HTTPURLResponse else {
        throw ServerError.unknown("Invalid response")
      }
      return (String(data: data, encoding: .utf8) ?? "", httpResponse)
    }

    #expect(result == "body-\(statusCode)")
    #expect(mockSession.requests.count == 2, "Should have made exactly 2 requests: login + operation, with no retry")
  }

  // MARK: - TOTP handling

  @Test(
    "A 2FA reply throws totpRequired after one login",
    arguments: ["No 2FA token found in JSON payload", "no 2fa token"]
  )
  func twoFactorReplyThrowsTotpRequired(message: String) async throws {
    mockSession.handlers = [
      { _ in
        (makeTwoFactorRequiredResponse(message: message), try requireHTTPResponse(statusCode: 400))
      }
    ]

    let session = makeSession()
    await #expect(throws: ServerError.totpRequired) { try await session.authorizedRequest(Self.alwaysSucceed) }
    #expect(mockSession.requests.count == 1)
  }

  @Test(
    "Another 400 bad request stays a server error",
    arguments: [
      #"{"error":{"key":"bad_request","message":"No password found in JSON payload","hint":null},"took":0.0003}"#,
      "<html>Bad Request</html>",
      ""
    ]
  )
  func otherBadRequestStaysServerError(body: String) async throws {
    mockSession.handlers = [
      { _ in
        (Data(body.utf8), try requireHTTPResponse(statusCode: 400))
      }
    ]

    let session = makeSession()
    await #expect(throws: ServerError.server(400, body)) { try await session.authorizedRequest(Self.alwaysSucceed) }
  }

  @Test("An app password login succeeds when 2FA is on")
  func appPasswordLoginSucceedsWhenTwoFactorIsOn() async throws {
    mockSession.handlers = [
      { _ in
        (makeAuthResponse(totp: true), try requireHTTPResponse())
      }
    ]

    let session = makeSession()
    let sid = try await session.authorizedRequest(Self.alwaysSucceed)
    #expect(sid == "test-sid")
  }

  @Test("Re-login throws totpRequired when 2FA was turned on")
  func reloginThrowsTotpRequiredWhenTwoFactorWasTurnedOn() async throws {
    mockSession.handlers = [
      { _ in
        (makeAuthResponse(sid: "sid-1"), try requireHTTPResponse())
      },
      { _ in
        (Data(), try requireHTTPResponse(statusCode: 401))
      },
      { _ in
        (makeTwoFactorRequiredResponse(), try requireHTTPResponse(statusCode: 400))
      }
    ]

    let session = makeSession()
    let operation = Self.makeOperation(session: mockSession)
    await #expect(throws: ServerError.totpRequired) { try await session.authorizedRequest(operation) }
    #expect(mockSession.requests.count == 3)
  }

  // MARK: - Concurrency

  @Test("Concurrent authorizedRequest calls coalesce into one login")
  func concurrentLoginCoalescing() async throws {
    mockSession.handlers = [
      { request in
        #expect(request.url?.path == "/api/auth")
        #expect(request.httpMethod == "POST")
        guard let response = makeHTTPResponse() else {
          throw ServerError.unknown("Failed to create response")
        }
        return (makeAuthResponse(), response)
      }
    ]

    let session = makeSession()

    async let first = session.authorizedRequest(Self.alwaysSucceed)
    async let second = session.authorizedRequest(Self.alwaysSucceed)
    let (firstResult, secondResult) = try await (first, second)

    #expect(firstResult == "test-sid")
    #expect(secondResult == "test-sid")
    #expect(mockSession.requests.count == 1, "Both callers should share a single login request")
  }
}

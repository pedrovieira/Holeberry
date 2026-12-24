import Foundation
import OSLog

/// Concrete session actor for a single Pi-hole v6 instance.
///
/// Login is lazy: the first ``authorizedRequest(_:)`` posts to `/api/auth`, and
/// concurrent callers share that one login.  After a 401, at most one caller
/// re-logs in for each session generation; the rest retry with the refreshed
/// SID.  ``close()`` is final: later requests throw `CancellationError`, a login
/// that lands after close deletes its own session, and the shared transport is
/// released once that happens.
actor AuthV6SessionProvider: AuthSessionProviding {
  private let host: URL
  private let password: String
  private let urlSession: any HTTPRequestable
  private let logger = Logger(subsystem: Logger.appSubsystem, category: "v6-session")

  private static let apiAuthPath = "/api/auth"
  private static let ftlSIDHeader = "X-FTL-SID"
  private static let encoder = JSONEncoder()
  private static let decoder = JSONDecoder()

  private var sid: String?
  private var csrf: String?
  /// True after a password-less (EMPTYPASS) login: no SID exists, auth not required.
  private var passwordless = false
  /// Increments on each published login.  A 401 only re-logs in for the
  /// generation it started with, so stale callers reuse a newer session.
  private var generation = 0
  private var loginTask: Task<AuthResponse, any Error>?
  /// Set when ``close()`` starts; never reset.
  private var closed = false

  var isPasswordless: Bool { passwordless }

  // MARK: - Init

  init(
    host: URL,
    password: String,
    urlSession: any HTTPRequestable
  ) {
    self.host = host
    self.password = password
    self.urlSession = urlSession
  }

  // MARK: - AuthSessionProviding

  func authorizedRequest<T>(
    _ operation: @Sendable (String) async throws -> (T, HTTPURLResponse)
  ) async throws -> T where T: Sendable {
    if closed { throw CancellationError() }
    if sid == nil && !passwordless {
      try await acquireSession()
    }
    if closed { throw CancellationError() }

    let usedGeneration = generation
    // Password-less servers have no SID; pass "" (callers skip the session header).
    let currentSid = sid ?? ""
    let (result, response) = try await operation(currentSid)

    // A 401 means the server rejected this request's authentication: the SID
    // expired after the idle timeout (e.g. the Mac slept), FTL restarted, the
    // session was revoked, or a password-less server now has a password.  Log
    // in again once and retry.  If the password changed, that login throws
    // `invalidCredentials`; if the server is still password-less (no SID), the
    // call throws `reauthenticationFailed` without a retry.
    guard response.statusCode == 401 else { return result }
    return try await retryAfterUnauthorized(operation, usedGeneration: usedGeneration)
  }

  /// Refreshes the session after a 401 and retries the operation once.
  private func retryAfterUnauthorized<T>(
    _ operation: @Sendable (String) async throws -> (T, HTTPURLResponse),
    usedGeneration: Int
  ) async throws -> T where T: Sendable {
    // A 401 refreshes the session when this call's generation is stale, and
    // also when a newer login is already in flight: the current SID is the one
    // that was just rejected, so retrying with it would fail again. Joining
    // that task sends no POST and retries with its SID.
    if closed { throw CancellationError() }
    if generation == usedGeneration || loginTask != nil {
      logger.debug("Got 401; re-authenticating and retrying once")
      try await acquireSession()
    }
    if closed { throw CancellationError() }
    // A newer login may have started while this call was resuming.  Joining it
    // sends no POST (loginTask is non-nil) and yields the newest SID.
    if loginTask != nil {
      try await acquireSession()
    }
    if closed { throw CancellationError() }

    guard let newSid = sid else {
      throw ServerError.reauthenticationFailed
    }
    let (retryResult, retryResponse) = try await operation(newSid)

    // close() is final.  A retry that comes back 401 after close must not
    // try to log in again; a successful retry still returns its result.
    if retryResponse.statusCode == 401 && closed {
      throw CancellationError()
    }
    guard retryResponse.statusCode != 401 else {
      throw ServerError.reauthenticationFailed
    }
    return retryResult
  }

  func close() async {
    guard !closed else { return }
    closed = true
    let pendingLogin = loginTask
    let currentSid = sid
    // Clear before the await so a concurrent caller sees the closed session.
    sid = nil
    csrf = nil

    if let currentSid {
      await revokeSession(currentSid)
    }

    guard let pendingLogin else {
      urlSession.invalidateAndCancel()
      return
    }
    let session = urlSession
    Task {
      _ = try? await pendingLogin.value
      // The login task sends its late DELETE before it completes.
      session.invalidateAndCancel()
    }
  }

  // MARK: - Private

  /// Acquires the shared session, accepting an existing in-flight login.
  ///
  /// Waiters only read the published state; the login task itself writes it.
  private func acquireSession() async throws {
    if closed { throw CancellationError() }

    let task = loginTask ?? makeLoginTask()
    loginTask = task

    do {
      _ = try await task.value
    } catch {
      if closed { throw CancellationError() }
      throw error
    }
    if closed { throw CancellationError() }
  }

  /// Starts the one login task for this flight.  Publication happens inside
  /// the task, so it runs exactly once even if every waiter is cancelled.
  private func makeLoginTask() -> Task<AuthResponse, any Error> {
    Task { [host, password, urlSession, logger] in
      guard !self.isClosedForLogin() else {
        self.loginFailed()
        throw CancellationError()
      }
      do {
        let response = try await Self.performLogin(
          host: host,
          password: password,
          urlSession: urlSession,
          logger: logger
        )
        if let lateSid = self.publish(response) {
          // Await the late DELETE inside the login task so transport release
          // only happens after the session is revoked.
          await self.revokeSession(lateSid)
        }
        return response
      } catch {
        self.loginFailed()
        throw error
      }
    }
  }

  /// Isolated read used by the login task before it sends anything.
  private func isClosedForLogin() -> Bool { closed }

  /// Stores a successful login.  When the session is closed, stores nothing
  /// and returns the SID that the login task must delete before it completes.
  private func publish(_ response: AuthResponse) -> String? {
    loginTask = nil

    if closed {
      return response.session.sid
    }

    if let newSid = response.session.sid {
      sid = newSid
      csrf = response.session.csrf
      passwordless = false
    } else {
      // FTL's EMPTYPASS: sid is null, auth not required; cache so we skip re-login.
      logger.debug("Password-less server detected — skipping session auth")
      sid = nil
      passwordless = true
    }
    generation += 1
    return nil
  }

  private func loginFailed() {
    loginTask = nil
  }

  /// Best-effort session revocation.  A failed DELETE is logged, never retried;
  /// the SID is never logged.
  private func revokeSession(_ sid: String) async {
    do {
      let (_, response) = try await urlSession.data(for: Self.makeDeleteRequest(host: host, sid: sid))
      guard let httpResponse = response as? HTTPURLResponse else {
        logger.error("Session revocation returned a non-HTTP response")
        return
      }
      if !httpResponse.isSuccess {
        logger.error("Session revocation failed with status \(httpResponse.statusCode, privacy: .public)")
      }
    } catch {
      logger.error("Session revocation failed: \(error.localizedDescription, privacy: .private)")
    }
  }

  /// FTL reports a full API seat table as a 429 with `error.key == "api_seats_exceeded"`.
  /// An unreadable body falls back to ordinary rate limiting.
  private static func isSessionLimit(_ data: Data) -> Bool {
    guard let body = try? decoder.decode(AuthErrorBody.self, from: data) else { return false }
    return body.error?.key == "api_seats_exceeded"
  }

  /// FTL reports a missing 2FA token as a 400 with `error.key == "bad_request"`
  /// and a message that mentions 2FA.  `bad_request` is a general key, so the
  /// message must match too.  An unreadable body returns false.
  private static func isTwoFactorRequired(_ data: Data) -> Bool {
    guard let body = try? decoder.decode(AuthErrorBody.self, from: data),
      body.error?.key == "bad_request",
      let message = body.error?.message
    else { return false }
    return message.localizedCaseInsensitiveContains("2FA")
  }

  private static func makeDeleteRequest(host: URL, sid: String) -> URLRequest {
    let url = host.appendingPathComponent(apiAuthPath)
    var request = URLRequest(url: url)
    request.httpMethod = "DELETE"
    request.setValue(sid, forHTTPHeaderField: ftlSIDHeader)
    request.timeoutInterval = 10
    return request
  }

  /// Posts the password and maps Pi-hole's response to a typed error.
  private static func performLogin(
    host: URL,
    password: String,
    urlSession: any HTTPRequestable,
    logger: Logger
  ) async throws -> AuthResponse {
    let url = host.appendingPathComponent(apiAuthPath)
    var request = URLRequest(url: url)
    request.httpMethod = "POST"
    request.setValue("application/json", forHTTPHeaderField: "Content-Type")
    request.timeoutInterval = 15

    let bodyDict = ["password": password]
    request.httpBody = try encoder.encode(bodyDict)

    let (data, response): (Data, URLResponse)
    do {
      (data, response) = try await urlSession.data(for: request)
    } catch {
      throw ServerError.transport(error)
    }

    guard let httpResponse = response as? HTTPURLResponse else {
      throw ServerError.unknown("Invalid response from auth endpoint")
    }

    guard httpResponse.isSuccess else {
      switch httpResponse.statusCode {
      case 400:
        if Self.isTwoFactorRequired(data) {
          throw ServerError.totpRequired
        }
        throw ServerError.server(400, String(data: data, encoding: .utf8))
      case 401:
        throw ServerError.invalidCredentials
      case 429:
        throw Self.isSessionLimit(data) ? ServerError.sessionLimitReached : ServerError.rateLimited
      default:
        throw ServerError.server(httpResponse.statusCode, String(data: data, encoding: .utf8))
      }
    }

    let authResponse: AuthResponse
    do {
      authResponse = try decoder.decode(AuthResponse.self, from: data)
    } catch {
      logger.error(
        """
        Auth response decode failed. Status \(httpResponse.statusCode). \
        Error: \(error.localizedDescription, privacy: .private)
        """
      )
      throw ServerError.decoding(error.localizedDescription)
    }

    logger.debug("Authenticated successfully")
    return authResponse
  }
}

// MARK: - Response types

private struct AuthResponse: Decodable {
  let session: Session

  /// FTL's `session.totp` means that 2FA is on, also after a successful app
  /// password login, so it is not read.
  struct Session: Decodable {
    /// `null` when the server has no password set (EMPTYPASS response).
    let sid: String?
    let csrf: String?
    let validity: TimeInterval?
  }
}

/// Error envelope from `/api/auth`. The key identifies a full session table; the key and message
/// identify a 2FA login failure.
private struct AuthErrorBody: Decodable {
  let error: BodyError?

  struct BodyError: Decodable {
    let key: String?
    let message: String?
  }
}

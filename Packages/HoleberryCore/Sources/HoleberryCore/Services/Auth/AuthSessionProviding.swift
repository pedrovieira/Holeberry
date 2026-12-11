import Foundation

/// Abstraction for a Pi-hole v6 session that owns the SID/CSRF lifecycle.
///
/// Sessions start lazily on the first ``authorizedRequest(_:)``.  Conforming
/// types coalesce concurrent logins, and a stale 401 causes at most one shared
/// re-login for each session generation.  No proactive refresh is performed;
/// Pi-hole v6 uses sliding-window sessions so every authenticated request is
/// itself a refresh.
package protocol AuthSessionProviding: Sendable {
  /// True when the server reported no password is set (FTL EMPTYPASS): no
  /// session exists and requests run without a SID.  Stays readable after
  /// ``close()``.
  var isPasswordless: Bool { get async }

  /// Runs `operation` with a valid SID, authenticating lazily and
  /// re-authenticating at most once on 401.
  ///
  /// - If no session exists yet one is acquired first.
  /// - A 401 causes at most one shared re-login for each session generation,
  ///   then `operation` is retried exactly once.  If the retry also 401s
  ///   ``ServerError/reauthenticationFailed`` is thrown.
  /// - When a re-login yields no SID (password-less server),
  ///   ``ServerError/reauthenticationFailed`` is thrown without a retry.
  /// - Other non-2xx responses (including 5xx) are returned as-is; the
  ///   caller owns that inspection.
  /// - After ``close()`` this throws `CancellationError` and sends nothing.
  func authorizedRequest<T>(
    _ operation: @Sendable (_ sid: String) async throws -> (T, HTTPURLResponse)
  ) async throws -> T where T: Sendable

  /// Ends the session and releases the transport.  Final: later requests throw
  /// `CancellationError`, and a second `close()` is a no-op.  Returns without
  /// waiting for an in-flight login; that login deletes its own session, and the
  /// transport is released after that.
  ///
  /// New requests fail at once.  Requests still in flight are cancelled when the
  /// transport is released, after session revocation; one that completes first
  /// returns its result (a 401 throws `CancellationError`).
  func close() async
}

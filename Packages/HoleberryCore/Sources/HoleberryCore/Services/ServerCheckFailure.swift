/// Terminal classification of a failed health check, applied only after the
/// request layer's own retry/reacquire logic is exhausted.
public enum ServerCheckFailure: Equatable, Sendable {
  case auth(AuthFailureReason)
  case unreachable
  case certificateRejected(host: String?)
  case unsupported

  public static func classify(_ error: ServerError) -> ServerCheckFailure {
    switch error {
    case .unsupported:
      return .unsupported
    case .tlsUntrusted(let host):
      return .certificateRejected(host: host)
    case .invalidCredentials, .reauthenticationFailed, .missingCredential, .unauthorized,
      .server(401, _), .totpRequired, .rateLimited, .sessionLimitReached:
      // `authReason` covers every case in this arm.
      return .auth(authReason(for: error) ?? .authenticationFailed)
    case .network, .decoding, .unexpectedResponse, .unknown, .invalidDomain, .invalidServerURL, .server:
      // `.invalidDomain` and `.invalidServerURL` are caller input, not a server
      // state; a health check never produces them, and this bucket is a formality.
      return .unreachable
    }
  }

  private static func authReason(for error: ServerError) -> AuthFailureReason? {
    switch error {
    case .invalidCredentials, .reauthenticationFailed:
      return .passwordMayHaveChanged
    case .missingCredential:
      return .missingCredential
    case .unauthorized:
      return .authenticationFailed
    case .server(let code, _) where code == 401:
      // v5: wrong token surfaces as HTTP 401 from api.php
      return .authenticationFailed
    case .totpRequired:
      return .totpRequired
    case .rateLimited:
      return .rateLimited
    case .sessionLimitReached:
      return .sessionLimitReached
    default:
      return nil
    }
  }
}

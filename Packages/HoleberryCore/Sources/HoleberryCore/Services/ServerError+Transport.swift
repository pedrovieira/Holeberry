import Foundation

extension ServerError {
  /// Maps a transport failure, keeping TLS trust failures distinguishable from
  /// ordinary network errors.
  public static func transport(_ error: any Error) -> ServerError {
    guard let urlError = error as? URLError else {
      return .network(error.localizedDescription)
    }
    switch urlError.code {
    case .serverCertificateUntrusted,
      .serverCertificateHasBadDate,
      .serverCertificateHasUnknownRoot,
      .serverCertificateNotYetValid:
      return .tlsUntrusted(host: urlError.failingURL?.host)
    default:
      return .network(error.localizedDescription)
    }
  }
}

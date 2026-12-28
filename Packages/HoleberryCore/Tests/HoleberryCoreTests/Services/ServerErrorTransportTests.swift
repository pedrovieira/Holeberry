import Foundation
import Testing

@testable import HoleberryCore

@Suite("ServerError transport mapping")
struct ServerErrorTransportTests {
  @Test(
    "Server certificate failures map to tlsUntrusted",
    arguments: [
      URLError.Code.serverCertificateUntrusted,
      URLError.Code.serverCertificateHasBadDate,
      URLError.Code.serverCertificateHasUnknownRoot,
      URLError.Code.serverCertificateNotYetValid
    ]
  )
  func certificateErrorsMapToTLSUntrusted(code: URLError.Code) throws {
    let url = try #require(URL(string: "https://proxy.home/admin/api.php?auth=secret"))
    let error = URLError(code, userInfo: [NSURLErrorFailingURLErrorKey: url])

    #expect(ServerError.transport(error) == .tlsUntrusted(host: "proxy.home"))
    #expect(ServerError.transport(URLError(code)) == .tlsUntrusted(host: nil))
  }

  @Test("Other URL errors map to network")
  func otherURLErrorsMapToNetwork() {
    let error = URLError(.notConnectedToInternet)

    #expect(ServerError.transport(error) == .network(error.localizedDescription))
  }

  @Test("Non-URL errors map to network")
  func nonURLErrorsMapToNetwork() {
    #expect(ServerError.transport(TransportTestError.unreachable) == .network("unreachable"))
  }
}

private enum TransportTestError: Error, LocalizedError {
  case unreachable

  var errorDescription: String? { "unreachable" }
}

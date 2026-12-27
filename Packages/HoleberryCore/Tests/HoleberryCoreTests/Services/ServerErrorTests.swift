import Foundation
import Testing

@testable import HoleberryCore

@Suite("ServerError")
struct ServerErrorTests {
  @Test func descriptions() {
    #expect(ServerError.unauthorized.errorDescription == "Couldn't sign in. Check your password or API token.")
    #expect(ServerError.network("timeout").errorDescription == "Network error: timeout")
    #expect(ServerError.server(500, nil).errorDescription == "Server error (500)")
    #expect(
      ServerError.server(500, "Internal Server Error").errorDescription
        == "Server error (500): Internal Server Error")
    #expect(ServerError.tlsUntrusted(host: nil).errorDescription == "Untrusted TLS certificate")
    #expect(ServerError.invalidDomain("bad domain").errorDescription == "Not a valid domain: bad domain")
    #expect(ServerError.decoding("bad JSON").errorDescription == "Holeberry couldn't read the server's response.")
    #expect(
      ServerError.unexpectedResponse("missing querytypes key").errorDescription
        == "This doesn't look like a Pi-hole. Check the address, port, and any proxy."
    )
    #expect(
      ServerError.totpRequired.errorDescription
        == "This Pi-hole uses two-factor authentication. Use an app password."
    )
    #expect(ServerError.unknown("something broke").errorDescription == "Unexpected error: something broke")
    #expect(
      ServerError.unsupported("Gravity updates via API are not supported by Pi-hole v5").errorDescription
        == "Gravity updates via API are not supported by Pi-hole v5"
    )
    #expect(ServerError.invalidCredentials.errorDescription == "Invalid Pi-hole password or app password.")
    #expect(ServerError.missingCredential.errorDescription == "No saved password or token for this server.")
    #expect(ServerError.rateLimited.errorDescription == "Too many sign-in attempts. Wait, then try again.")
    #expect(
      ServerError.reauthenticationFailed.errorDescription
        == "Session re-authentication failed. The Pi-hole may be unreachable or the password was changed."
    )
    #expect(
      ServerError.sessionLimitReached.errorDescription
        == "Pi-hole session limit reached. Sign out from other clients."
    )
  }

  @Test func logDescriptions() {
    #expect(ServerError.decoding("bad JSON").logDescription == "Failed to parse response: bad JSON")
    #expect(
      ServerError.unexpectedResponse("missing querytypes key").logDescription
        == "Unexpected response: missing querytypes key"
    )

    let others: [ServerError] = [
      .unauthorized,
      .network("timeout"),
      .server(500, nil),
      .tlsUntrusted(host: nil),
      .invalidDomain("bad domain"),
      .invalidServerURL,
      .totpRequired,
      .invalidCredentials,
      .missingCredential,
      .rateLimited,
      .reauthenticationFailed,
      .sessionLimitReached,
      .unknown("something broke"),
      .unsupported("not supported")
    ]
    for error in others {
      #expect(error.logDescription == (error.errorDescription ?? ""))
    }
  }

  @Test func equality() {
    #expect(ServerError.unauthorized == ServerError.unauthorized)
    #expect(ServerError.unauthorized != ServerError.totpRequired)
    #expect(ServerError.network("x") == ServerError.network("x"))
    #expect(ServerError.network("x") != ServerError.network("y"))
    #expect(ServerError.unsupported("x") == ServerError.unsupported("x"))
    #expect(ServerError.unsupported("x") != ServerError.unsupported("y"))
    #expect(ServerError.unexpectedResponse("x") == ServerError.unexpectedResponse("x"))
    #expect(ServerError.unexpectedResponse("x") != ServerError.unexpectedResponse("y"))
  }
}

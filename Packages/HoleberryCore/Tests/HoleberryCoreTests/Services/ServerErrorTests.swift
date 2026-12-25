import Foundation
import Testing

@testable import HoleberryCore

@Suite("ServerError")
struct ServerErrorTests {
  @Test func descriptions() {
    #expect(ServerError.unauthorized.errorDescription == "Authentication failed. Check your credential.")
    #expect(ServerError.network("timeout").errorDescription == "Network error: timeout")
    #expect(ServerError.server(500, nil).errorDescription == "Server error (500)")
    #expect(
      ServerError.server(500, "Internal Server Error").errorDescription
        == "Server error (500): Internal Server Error")
    #expect(ServerError.tlsUntrusted.errorDescription == "Untrusted TLS certificate")
    #expect(ServerError.invalidDomain("bad domain").errorDescription == "Not a valid domain: bad domain")
    #expect(ServerError.decoding("bad JSON").errorDescription == "Failed to parse response: bad JSON")
    #expect(
      ServerError.unexpectedResponse("missing querytypes key").errorDescription
        == "The server's reply does not look like a Pi-hole response: missing querytypes key. "
        + "Check the address and port, and any proxy between Holeberry and the server."
    )
    #expect(ServerError.totpRequired.errorDescription == "This Pi-hole uses 2FA. Use an app password.")
    #expect(ServerError.unknown("something broke").errorDescription == "Unexpected error: something broke")
    #expect(
      ServerError.unsupported("Gravity updates via API are not supported by Pi-hole v5").errorDescription
        == "Gravity updates via API are not supported by Pi-hole v5"
    )
    #expect(ServerError.invalidCredentials.errorDescription == "Invalid Pi-hole password or application password.")
    #expect(ServerError.rateLimited.errorDescription == "Login rate limited. Please wait before trying again.")
    #expect(
      ServerError.reauthenticationFailed.errorDescription
        == "Session re-authentication failed. The Pi-hole may be unreachable or the password was changed."
    )
    #expect(
      ServerError.sessionLimitReached.errorDescription
        == "Pi-hole session limit reached. Sign out from other clients."
    )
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

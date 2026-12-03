import Foundation
import Testing

@testable import HoleberryCore

@Suite("PiholeError")
struct PiholeErrorTests {
  @Test func descriptions() {
    #expect(PiholeError.unauthorized.errorDescription == "Authentication failed. Check your credential.")
    #expect(PiholeError.network("timeout").errorDescription == "Network error: timeout")
    #expect(PiholeError.server(500, nil).errorDescription == "Server error (500)")
    #expect(
      PiholeError.server(500, "Internal Server Error").errorDescription
        == "Server error (500): Internal Server Error")
    #expect(PiholeError.tlsUntrusted.errorDescription == "Untrusted TLS certificate")
    #expect(PiholeError.invalidDomain("bad domain").errorDescription == "Not a valid domain: bad domain")
    #expect(PiholeError.decoding("bad JSON").errorDescription == "Failed to parse response: bad JSON")
    #expect(
      PiholeError.unexpectedResponse("missing querytypes key").errorDescription
        == "The server's reply does not look like a Pi-hole response: missing querytypes key. "
        + "Check the address and port, and any proxy between Holeberry and the server."
    )
    #expect(PiholeError.totpRequired.errorDescription == "TOTP code required for 2FA")
    #expect(PiholeError.unknown("something broke").errorDescription == "Unexpected error: something broke")
    #expect(
      PiholeError.unsupported("Gravity updates via API are not supported by Pi-hole v5").errorDescription
        == "Gravity updates via API are not supported by Pi-hole v5"
    )
    #expect(PiholeError.invalidCredentials.errorDescription == "Invalid Pi-hole password or application password.")
    #expect(PiholeError.rateLimited.errorDescription == "Login rate limited. Please wait before trying again.")
    #expect(
      PiholeError.reauthenticationFailed.errorDescription
        == "Session re-authentication failed. The Pi-hole may be unreachable or the password was changed."
    )
    #expect(
      PiholeError.sessionLimitReached.errorDescription
        == "Pi-hole session limit reached. Sign out from other clients."
    )
  }

  @Test func equality() {
    #expect(PiholeError.unauthorized == PiholeError.unauthorized)
    #expect(PiholeError.unauthorized != PiholeError.totpRequired)
    #expect(PiholeError.network("x") == PiholeError.network("x"))
    #expect(PiholeError.network("x") != PiholeError.network("y"))
    #expect(PiholeError.unsupported("x") == PiholeError.unsupported("x"))
    #expect(PiholeError.unsupported("x") != PiholeError.unsupported("y"))
    #expect(PiholeError.unexpectedResponse("x") == PiholeError.unexpectedResponse("x"))
    #expect(PiholeError.unexpectedResponse("x") != PiholeError.unexpectedResponse("y"))
  }
}

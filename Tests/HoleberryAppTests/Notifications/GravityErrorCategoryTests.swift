import Foundation
import HoleberryCore
import Testing

// Inventory rows 29-30: PiholeError to notification subtext category.
@Suite("Gravity error category")
@MainActor
struct GravityErrorCategoryTests {
  @Test("every error maps to its short category")
  func everyCase() {
    let cases: [(PiholeError, String)] = [
      (.unauthorized, "authentication"),
      (.invalidCredentials, "authentication"),
      (.network("x"), "network"),
      (.server(500, nil), "server error"),
      (.tlsUntrusted, "untrusted certificate"),
      (.invalidDomain("x"), "invalid domain"),
      (.invalidServerURL, "invalid server URL"),
      (.decoding("x"), "response parsing"),
      (.unexpectedResponse("x"), "unexpected response"),
      (.totpRequired, "2FA required"),
      (.missingCredential, "missing credential"),
      (.rateLimited, "rate limited"),
      (.reauthenticationFailed, "re-authentication failed"),
      (.sessionLimitReached, "session limit"),
      (.unknown("x"), "unexpected error"),
      (.unsupported("x"), "unsupported")
    ]
    for (error, expected) in cases {
      #expect(error.gravityErrorCategory == expected)
    }
  }

  @Test("associated values do not change the category")
  func associatedValuesIgnored() {
    #expect(PiholeError.network("a").gravityErrorCategory == PiholeError.network("b").gravityErrorCategory)
    #expect(PiholeError.server(500, nil).gravityErrorCategory == PiholeError.server(401, "x").gravityErrorCategory)
  }
}

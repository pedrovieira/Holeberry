import Foundation
import Testing

@testable import HoleberryCore

private struct URLFallbackCase {
  let input: String
  let expected: String
  let secrets: [String]
}

@Suite("AgentReplyText")
struct AgentReplyTextTests {
  @Test("publicURLString requires a parsed host before stripping user info")
  func publicURLStringRequiresHost() {
    let hostless = "user:secret@example.com"
    #expect(URLComponents(string: hostless)?.host == nil)
    #expect(AgentReplyText.publicURLString(hostless).isEmpty)
    #expect(AgentReplyText.publicURLString("pi.hole") == "pi.hole")
    #expect(AgentReplyText.publicURLString("pi.hole:8080") == "pi.hole:8080")
  }

  @Test("failure explains a missing credential and two-factor sign-in")
  func failureMissingCredentialAndTwoFactor() {
    #expect(
      AgentReplyText.failure(label: "Home", error: .missingCredential)
        == "Home has no saved password or token. Add it in Holeberry Settings."
    )
    #expect(
      AgentReplyText.failure(label: "Home", error: .totpRequired)
        == "Home needs an app password, because two-factor sign-in is on."
    )
    #expect(
      AgentReplyText.failure(label: "Home", error: .unauthorized)
        == "Home did not accept the saved password or token."
    )
    #expect(
      AgentReplyText.failure(label: "Home", error: .reauthenticationFailed)
        == "Home did not accept the saved password or token."
    )
    #expect(
      AgentReplyText.failure(label: "Home", error: .rateLimited)
        == "Home does not allow a new sign-in now. Try again later."
    )
    #expect(
      AgentReplyText.failure(label: "Home", error: .sessionLimitReached)
        == "Home does not allow a new sign-in now. Try again later."
    )
  }

  @Test("publicURLString strips userinfo when URLComponents cannot parse")
  func publicURLStringFallback() {
    let cases: [URLFallbackCase] = [
      URLFallbackCase(
        input: "https://user:pass@example.com:badport/some/path",
        expected: "https://example.com:badport/some/path",
        secrets: ["user", "pass"]
      ),
      URLFallbackCase(
        input: "http://user:p@ss@example.com:notaport/path",
        expected: "http://example.com:notaport/path",
        secrets: ["user", "p@ss", "ss"]
      ),
      URLFallbackCase(
        input: "user name:pass@example.com:notaport",
        expected: "",
        secrets: ["user", "pass"]
      )
    ]

    for item in cases {
      #expect(URLComponents(string: item.input) == nil)
      let output = AgentReplyText.publicURLString(item.input)
      #expect(output == item.expected)
      for secret in item.secrets {
        #expect(!output.contains(secret))
      }
    }
  }
}

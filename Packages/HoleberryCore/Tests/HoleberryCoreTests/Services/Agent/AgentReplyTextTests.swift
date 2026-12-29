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

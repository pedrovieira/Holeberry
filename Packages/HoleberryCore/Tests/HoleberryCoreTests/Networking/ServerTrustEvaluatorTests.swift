import Foundation
import Testing

@testable import HoleberryCore

@Suite("ServerTrustEvaluator")
struct ServerTrustEvaluatorTests {
  @Test("The decision table is evaluate-first and pin-only on rejection")
  func decisionTable() {
    #expect(
      ServerTrustEvaluator.decide(systemTrusted: true, leafSHA256: "abc", pin: "abc")
        == .performDefaultHandling)
    #expect(
      ServerTrustEvaluator.decide(systemTrusted: true, leafSHA256: "abc", pin: "other")
        == .performDefaultHandling)
    #expect(
      ServerTrustEvaluator.decide(systemTrusted: false, leafSHA256: "abc", pin: "abc")
        == .acceptPinned)
    #expect(
      ServerTrustEvaluator.decide(systemTrusted: false, leafSHA256: "abc", pin: "other")
        == .performDefaultHandling)
    #expect(
      ServerTrustEvaluator.decide(systemTrusted: false, leafSHA256: "abc", pin: nil)
        == .performDefaultHandling)
  }

  @Test("sha256Hex matches the openssl fingerprint of the DER fixture")
  func fingerprintMatchesOpenSSL() throws {
    let base64 = CertificateFixture.derBase64.filter { !$0.isWhitespace }
    let der = try #require(Data(base64Encoded: base64))

    #expect(ServerTrustEvaluator.sha256Hex(of: der) == CertificateFixture.fingerprintSHA256)
  }
}

/// A self-signed certificate generated once with:
/// `openssl req -x509 -newkey rsa:2048 -nodes -subj "/CN=holeberry-test.local" -sha256`
/// and checked with `openssl x509 -noout -fingerprint -sha256`.
private enum CertificateFixture {
  static let fingerprintSHA256 = "1eaa69994f1941ba00c9649744d1773c768fa3a69731fdcb97c7f71f27b18192"

  static let derBase64 = """
    MIIC/jCCAeagAwIBAgIUcMivZ724BvZOSbz+iWZ0+Sggvz8wDQYJKoZIhvcNAQELBQAwHzEdMBsGA1UE
    AwwUaG9sZWJlcnJ5LXRlc3QubG9jYWwwHhcNMjYxMjA1MTQxMDMxWhcNMzYxMjAyMTQxMDMxWjAfMR0w
    GwYDVQQDDBRob2xlYmVycnktdGVzdC5sb2NhbDCCASIwDQYJKoZIhvcNAQEBBQADggEPADCCAQoCggEB
    AM+RoDV5t3sMLIyZI/kKF/eqGoKxuqQ5w4NLJWRZ8mG+exVSnoxpygJa2Odn/ZOLUNSEXCGzsG7PYou
    LwnOSFtQxL+4WFVX28jNV9bTOpZ+e1QGh1ZBkFMgUo2lVkCLNTWmijtxve3w3fkkGC4n9rLsc+z4YiUK
    9ikDpMbuhlO6Vcbjl2iRjT/97xxyLfVszCG+KgcocWk8sB/uZxu5LY7oa6z0ZzEggd2o+aZdHuYXtNa5
    Y1A1L10qC3n0lCaHjBCuhQTp6kW1CiRN+A9dOdrjGB15xuuoZ3cVLbsU9tlz1AVYRp+JP27R9DRBeCD/
    u328CH7jrQ2/n9DDqgGhAWcsCAwEAAaMyMDAwHQYDVR0OBBYEFLkwVUQc1HD4VQiXyrNy/Pt/PVEUMA8G
    A1UdEwEB/wQFMAMBAf8wDQYJKoZIhvcNAQELBQADggEBABOkLwgW0QkPnkXM6LbDUwBI45N8kdqGN5bk
    hgo5Q1nmxwVkgf/gjeJX+FXFQXjcf3lAh2iT8LGX3gHTYsBOSVvpcaDIPvNa3+sxQj4qItEZuJmq3uY8
    OlWrTEImAcOBEuUVJ9liOIcYrFy2+h5JdttXpYbNuONzZiVlayzADG+yptcPobqGbyRxOwOmqYymOmwH
    rFOEikkXdaAhRczW6GQwz6x7IaQhHw7CJTpbHh2FH+G0CemC7FASen6E7te54bqEU6fJpSQLSh50oG8zj
    AoqQOpFiTikD34wl8RMjvZiLAYdXYO+4fmTICENZhOYqhQ5qlyshLjDV8p1dMyvphk=
    """
}

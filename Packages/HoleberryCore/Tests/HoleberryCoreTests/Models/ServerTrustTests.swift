import Foundation
import HoleberryCoreTestSupport
import Testing

@testable import HoleberryCore

@Suite("ServerTrust")
struct ServerTrustTests {
  @Test("The system case encodes to a stable JSON literal")
  func systemJSONLiteral() throws {
    let data = try TestJSON.encoder.encode(ServerTrust.system)
    let json = try #require(String(bytes: data, encoding: .utf8))

    #expect(json == #"{"kind":"system"}"#)
    #expect(try TestJSON.decoder.decode(ServerTrust.self, from: data) == .system)
  }

  @Test("The pinned case encodes to a stable JSON literal")
  func pinnedJSONLiteral() throws {
    let trust = ServerTrust.pinned(sha256: "abc123")
    let data = try TestJSON.encoder.encode(trust)
    let json = try #require(String(bytes: data, encoding: .utf8))

    #expect(json == #"{"kind":"pinned","sha256":"abc123"}"#)
    #expect(try TestJSON.decoder.decode(ServerTrust.self, from: data) == trust)
  }

  @Test("Only the pinned case exposes a certificate pin")
  func pinOnlyForPinnedTrust() {
    #expect(ServerTrust.system.pinnedCertificateSHA256 == nil)
    #expect(ServerTrust.pinned(sha256: "abc123").pinnedCertificateSHA256 == "abc123")
  }

  @Test("formattedFingerprint uppercases colon-separated byte pairs")
  func formattedFingerprintPairs() {
    #expect(ServerTrust.formattedFingerprint("ab12cd") == "AB:12:CD")
  }

  @Test("formattedFingerprint keeps an odd trailing character")
  func formattedFingerprintOddLength() {
    #expect(ServerTrust.formattedFingerprint("ab12c") == "AB:12:C")
  }

  @Test("formattedFingerprint returns an empty string for empty input")
  func formattedFingerprintEmpty() {
    #expect(ServerTrust.formattedFingerprint("").isEmpty)
  }
}

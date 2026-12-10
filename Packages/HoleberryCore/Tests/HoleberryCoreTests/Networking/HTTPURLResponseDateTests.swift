import Foundation
import Testing

@testable import HoleberryCore

@Suite("HTTPURLResponse.serverDate")
struct HTTPURLResponseDateTests {
  private static let testURL = URL(string: "http://test.local")!

  @Test(
    "Parses every HTTP-date format from RFC 9110",
    arguments: [
      "Sun, 06 Nov 1994 08:49:37 GMT",
      "Sunday, 06-Nov-94 08:49:37 GMT",
      "Sun Nov  6 08:49:37 1994"
    ]
  )
  func parsesAllFormats(date: String) throws {
    let response = try #require(Self.makeResponse(headerFields: ["Date": date]))
    #expect(response.serverDate == Date(timeIntervalSince1970: 784_111_777))
  }

  @Test("Returns nil when the Date header is missing")
  func missingHeader() throws {
    let response = try #require(Self.makeResponse(headerFields: nil))
    #expect(response.serverDate == nil)
  }

  @Test("Returns nil for an unparseable Date header")
  func garbageHeader() throws {
    let response = try #require(Self.makeResponse(headerFields: ["Date": "not a date"]))
    #expect(response.serverDate == nil)
  }

  private static func makeResponse(headerFields: [String: String]?) -> HTTPURLResponse? {
    HTTPURLResponse(
      url: testURL,
      statusCode: 200,
      httpVersion: nil,
      headerFields: headerFields
    )
  }
}

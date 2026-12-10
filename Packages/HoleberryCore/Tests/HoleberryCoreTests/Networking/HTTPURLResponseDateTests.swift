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

  /// RFC 9110 uses a rolling 50-year window: year 60 maps to 2060 now, while a
  /// fixed 1950...2049 window would map it to 1960.
  @Test("A rolling 50-year window maps an RFC 850 year 60 to 2060")
  func rfc850TwoDigitYearUsesRollingWindow() throws {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = try #require(TimeZone(secondsFromGMT: 0))
    var components = DateComponents()
    components.year = 2060
    components.month = 11
    components.day = 6
    components.hour = 8
    components.minute = 49
    components.second = 37
    let expected = try #require(calendar.date(from: components))
    let response = try #require(
      Self.makeResponse(headerFields: ["Date": "Sunday, 06-Nov-60 08:49:37 GMT"]))
    #expect(response.serverDate == expected)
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

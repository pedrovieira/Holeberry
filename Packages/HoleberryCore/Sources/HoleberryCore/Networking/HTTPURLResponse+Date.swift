import Foundation

extension HTTPURLResponse {
  /// The standard HTTP `Date` header (RFC 9110 §6.6.1), parsed per §5.6.7.
  ///
  /// Servers send IMF-fixdate; recipients must also accept the obsolete RFC 850
  /// and asctime forms. The POSIX locale keeps the parse independent of the Mac's
  /// locale and calendar. `nil` when the header is missing or unparseable.
  var serverDate: Date? {
    guard let value = value(forHTTPHeaderField: "Date") else { return nil }
    if let date = Self.makeFormatter("EEE, dd MMM yyyy HH:mm:ss zzz").date(from: value) {
      return date
    }
    let rfc850 = Self.makeFormatter("EEEE, dd-MMM-yy HH:mm:ss zzz")
    rfc850.twoDigitStartDate = Self.rfc850TwoDigitStartDate()
    if let date = rfc850.date(from: value) {
      return date
    }
    let singleSpaced = value.split(whereSeparator: \.isWhitespace).joined(separator: " ")
    return Self.makeFormatter("EEE MMM d HH:mm:ss yyyy").date(from: singleSpaced)
  }

  private static func makeFormatter(_ format: String) -> DateFormatter {
    let formatter = DateFormatter()
    formatter.locale = Locale(identifier: "en_US_POSIX")
    formatter.timeZone = TimeZone(secondsFromGMT: 0)
    formatter.calendar = Calendar(identifier: .gregorian)
    formatter.dateFormat = format
    return formatter
  }

  /// The RFC 9110 two-digit-year rule: years more than 50 years ahead mean the
  /// most recent past year with those digits.
  private static func rfc850TwoDigitStartDate() -> Date {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = TimeZone(secondsFromGMT: 0) ?? .current
    let now = Date()
    return calendar.date(byAdding: .year, value: -50, to: now)
      ?? now.addingTimeInterval(-50 * 365.2425 * 24 * 60 * 60)
  }
}

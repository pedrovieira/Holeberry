import Foundation
import Testing

@Suite("DurationSegments")
struct DurationSegmentsTests {
  private func components(of segments: DurationSegments) -> [Int] {
    [segments.hours, segments.minutes, segments.seconds]
  }

  @Test(arguments: [
    (0, [0, 0, 0]),
    (59, [0, 0, 59]),
    (60, [0, 1, 0]),
    (3661, [1, 1, 1]),
    (86399, [23, 59, 59])
  ])
  func splitsSecondsIntoComponents(seconds: TimeInterval, expected: [Int]) {
    #expect(components(of: DurationSegments(seconds: seconds)) == expected)
  }

  @Test(arguments: [
    (86400, [24, 0, 0]),
    (90000, [25, 0, 0])
  ])
  func doesNotClampHoursToTwentyThree(seconds: TimeInterval, expected: [Int]) {
    #expect(components(of: DurationSegments(seconds: seconds)) == expected)
  }

  @Test func negativeSecondsClampToZero() {
    #expect(components(of: DurationSegments(seconds: -5)) == [0, 0, 0])
  }

  @Test func fractionalSecondsTruncate() {
    #expect(components(of: DurationSegments(seconds: 59.9)) == [0, 0, 59])
  }

  @Test func totalSecondsSumsComponents() {
    #expect(DurationSegments(hours: 1, minutes: 2, seconds: 3).totalSeconds == 3723)
  }

  @Test(arguments: [
    (0, 0, 0, "0 seconds"),
    (1, 0, 0, "1 hours"),
    (0, 5, 30, "5 minutes 30 seconds"),
    (2, 0, 1, "2 hours 1 seconds")
  ])
  func accessibilityDescriptionUsesNoPluralisation(
    hours: Int,
    minutes: Int,
    seconds: Int,
    expected: String
  ) {
    let segments = DurationSegments(hours: hours, minutes: minutes, seconds: seconds)
    #expect(segments.accessibilityDescription == expected)
  }
}

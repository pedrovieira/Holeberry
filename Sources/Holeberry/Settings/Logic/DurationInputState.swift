import Foundation

/// Mutable segment and typing-buffer state for the duration input field.
struct DurationInputState: Equatable, Sendable {
  private static let ranges: [ClosedRange<Int>] = [
    0...23,
    0...59,
    0...59
  ]

  private(set) var values: [Int]
  private(set) var activeIndex: Int

  private var typedDigits = ""
  private var lastKeyTime = Date.distantPast

  /// Splits seconds into values and starts with the minutes segment active.
  init(seconds: TimeInterval) {
    let segments = DurationSegments(seconds: seconds)
    self.values = [segments.hours, segments.minutes, segments.seconds]
    self.activeIndex = 1
  }

  /// Replaces values from seconds without changing the active segment or typing buffer.
  mutating func setSeconds(_ seconds: TimeInterval) {
    let segments = DurationSegments(seconds: seconds)
    values = [segments.hours, segments.minutes, segments.seconds]
  }

  /// Moves the active segment within bounds and clears the typing buffer.
  mutating func moveActive(by delta: Int) {
    let maxIndex = Self.ranges.count - 1
    activeIndex = Swift.min(Swift.max(activeIndex + delta, 0), maxIndex)
    typedDigits = ""
  }

  /// Adjusts the active segment with wraparound and clears the typing buffer.
  mutating func adjust(by delta: Int) {
    let range = Self.ranges[activeIndex]
    var newValue = values[activeIndex] + delta
    if newValue > range.upperBound { newValue = range.lowerBound }
    if newValue < range.lowerBound { newValue = range.upperBound }
    values[activeIndex] = newValue
    typedDigits = ""
  }

  /// Types one digit at the given time.
  mutating func typeDigit(_ digit: Int, now: Date) {
    if now.timeIntervalSince(lastKeyTime) > 1.2 { typedDigits = "" }
    lastKeyTime = now

    typedDigits.append(String(digit))
    if typedDigits.count > 2 { typedDigits = String(typedDigits.suffix(2)) }

    let range = Self.ranges[activeIndex]
    let typedValue = Int(typedDigits) ?? digit
    values[activeIndex] = min(typedValue, range.upperBound)

    if typedDigits.count == 2 || typedValue * 10 > range.upperBound {
      typedDigits = ""
      moveActive(by: 1)
    }
  }

  /// Selects a segment and clears the typing buffer.
  mutating func select(_ index: Int) {
    activeIndex = index
    typedDigits = ""
  }
}

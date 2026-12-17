import Foundation

/// The result rule for a duration picker alert.
enum DurationPickerResult {
  /// Returns the chosen seconds only when the picker was confirmed with a positive value.
  static func duration(confirmed: Bool, seconds: TimeInterval) -> TimeInterval? {
    guard confirmed, seconds > 0 else { return nil }
    return seconds
  }
}

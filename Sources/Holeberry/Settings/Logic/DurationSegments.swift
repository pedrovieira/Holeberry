import Foundation

/// Whole-hour, minute, and second components of a duration.
struct DurationSegments: Equatable, Sendable {
  let hours: Int
  let minutes: Int
  let seconds: Int

  /// Splits seconds into components. Negative values clamp to zero and fractions truncate.
  init(seconds: TimeInterval) {
    let total = max(0, Int(seconds))
    self.init(hours: total / 3600, minutes: (total / 60) % 60, seconds: total % 60)
  }

  /// Creates segments from existing component values.
  init(hours: Int, minutes: Int, seconds: Int) {
    self.hours = hours
    self.minutes = minutes
    self.seconds = seconds
  }

  /// The components converted back to whole seconds.
  var totalSeconds: TimeInterval {
    TimeInterval(hours * 3600 + minutes * 60 + seconds)
  }

  /// Unpluralised accessibility text for the components.
  var accessibilityDescription: String {
    var parts: [String] = []
    if hours > 0 { parts.append("\(hours) hours") }
    if minutes > 0 { parts.append("\(minutes) minutes") }
    if seconds > 0 || parts.isEmpty { parts.append("\(seconds) seconds") }
    return parts.joined(separator: " ")
  }
}

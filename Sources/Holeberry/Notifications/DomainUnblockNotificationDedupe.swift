import Foundation

/// Remembers the last domain that produced a notification. Events for the same
/// domain inside the window are the same unblock episode.
struct DomainUnblockNotificationDedupe {
  static let window: TimeInterval = 60

  private var lastNotification: (domain: String, date: Date)?

  mutating func shouldNotify(domain: String, now: Date) -> Bool {
    if let last = lastNotification,
      last.domain == domain,
      now.timeIntervalSince(last.date) < Self.window
    {
      return false
    }
    lastNotification = (domain, now)
    return true
  }
}

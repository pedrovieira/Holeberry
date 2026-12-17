import Foundation
import HoleberryCore

/// Rules for the list of numeric unblock durations.
enum DurationListRules {
  /// True when the list is exactly the default entries, including order and ids.
  static func isAtDefaults(_ durations: [UnblockDurationEntry]) -> Bool {
    durations == UnblockDurationEntry.defaultEntries
  }

  /// The default list, with its stable ids.
  static func resetToDefaults() -> [UnblockDurationEntry] {
    UnblockDurationEntry.defaultEntries
  }

  /// True while another duration can be added.
  static func canAdd(_ durations: [UnblockDurationEntry]) -> Bool {
    durations.count < UnblockDurationEntry.maxCount
  }

  /// Appends a new entry unless the value already exists or the list is full.
  static func adding(
    seconds: TimeInterval,
    to durations: [UnblockDurationEntry]
  ) -> [UnblockDurationEntry] {
    guard canAdd(durations) else { return durations }
    guard !durations.contains(where: { $0.seconds == seconds }) else { return durations }
    return durations + [UnblockDurationEntry(seconds: seconds)]
  }

  /// Default entries whose seconds are not present in the list, in default order.
  static func missingDefaults(in durations: [UnblockDurationEntry]) -> [UnblockDurationEntry] {
    UnblockDurationEntry.defaultEntries.filter { defaultEntry in
      !durations.contains { $0.seconds == defaultEntry.seconds }
    }
  }

  /// Appends a copy of the default entry with a new id unless the list is full.
  static func reAdding(
    _ defaultEntry: UnblockDurationEntry,
    to durations: [UnblockDurationEntry]
  ) -> [UnblockDurationEntry] {
    guard canAdd(durations) else { return durations }
    return durations + [UnblockDurationEntry(seconds: defaultEntry.seconds)]
  }

  /// Moves the dragged entry to the target entry's slot, matching by id.
  static func moving(
    from draggedID: UUID,
    to targetID: UUID,
    in durations: [UnblockDurationEntry]
  ) -> [UnblockDurationEntry] {
    guard
      let fromIndex = durations.firstIndex(where: { $0.id == draggedID }),
      let toIndex = durations.firstIndex(where: { $0.id == targetID }),
      fromIndex != toIndex
    else { return durations }
    var reordered = durations
    let movedEntry = reordered.remove(at: fromIndex)
    reordered.insert(movedEntry, at: toIndex)
    return reordered
  }

  /// The confirmation title for deleting an entry, or an empty string when none is pending.
  static func deleteTitle(for entry: UnblockDurationEntry?) -> String {
    guard let entry else { return "" }
    return "Delete \(UnblockDurationFormatter.string(from: entry.seconds))?"
  }
}

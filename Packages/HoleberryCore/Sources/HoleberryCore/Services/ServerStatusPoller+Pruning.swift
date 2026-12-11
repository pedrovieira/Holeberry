import Foundation

extension ServerStatusPoller {
  /// Returns the IDs of `new` whose per-server state survives a publish:
  /// removed servers are absent, and servers whose connection changed are
  /// absent because their old diagnosis no longer describes them.
  nonisolated static func retainedIDs(of new: [ServerConfig], replacing old: [ServerConfig]) -> Set<UUID> {
    unchangedIDs(from: old, current: new)
      .union(Set(new.map(\.id)).subtracting(old.map(\.id)))
  }

  /// Returns the IDs present in both lists whose connection settings are
  /// unchanged. A result or diagnosis for any other id describes a connection
  /// that no longer exists, so it must be discarded instead of written back.
  nonisolated static func unchangedIDs(from snapshot: [ServerConfig], current: [ServerConfig]) -> Set<UUID> {
    let snapshotByID = Dictionary(uniqueKeysWithValues: snapshot.map { ($0.id, $0) })
    return Set(
      current.compactMap { config in
        guard let previous = snapshotByID[config.id] else { return nil }
        return previous.hasSameConnection(as: config) ? config.id : nil
      })
  }
}

import Foundation

extension ServerStatusPoller {
  /// Returns the IDs of `new` whose per-server state survives a publish:
  /// removed servers are absent, and servers whose connection changed are
  /// absent because their old diagnosis no longer describes them.
  nonisolated static func retainedIDs(of new: [ServerConfig], replacing old: [ServerConfig]) -> Set<UUID> {
    let oldByID = Dictionary(uniqueKeysWithValues: old.map { ($0.id, $0) })
    return Set(
      new.compactMap { config in
        guard let previous = oldByID[config.id] else { return config.id }
        return previous.hasSameConnection(as: config) ? config.id : nil
      })
  }
}

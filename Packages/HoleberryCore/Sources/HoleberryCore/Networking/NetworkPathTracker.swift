/// Turns path updates into events. The first satisfied path gives no event, because every job already runs at launch.
struct NetworkPathTracker<Path: Equatable> {
  private(set) var isConnected = true
  private var lastPath: Path?

  mutating func update(isSatisfied: Bool, path: Path) -> NetworkPathEvent? {
    let wasConnected = isConnected
    let previousPath = lastPath
    isConnected = isSatisfied
    lastPath = path

    if !isSatisfied {
      return wasConnected ? .lost : nil
    }
    if !wasConnected {
      return .available
    }
    guard let previousPath else { return nil }
    return previousPath == path ? nil : .available
  }
}

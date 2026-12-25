import Combine
import Foundation
import Network

/// Monitors network reachability using NWPathMonitor.
@MainActor
public final class ReachabilityMonitor: NetworkReachabilityMonitoring {
  public var isConnected: Bool { tracker.isConnected }
  public private(set) var pathGeneration = 0

  public var events: AnyPublisher<NetworkPathEvent, Never> { eventSubject.eraseToAnyPublisher() }

  public var onConnect: (() -> Void)?

  private let monitor = NWPathMonitor()
  private let eventSubject = PassthroughSubject<NetworkPathEvent, Never>()
  private var tracker = NetworkPathTracker<NWPath>()

  public init() {
    monitor.pathUpdateHandler = { [weak self] path in
      MainActor.assumeIsolated {
        self?.handle(path)
      }
    }
    monitor.start(queue: DispatchQueue.main)
  }

  deinit {
    monitor.cancel()
  }

  private func handle(_ path: NWPath) {
    let wasConnected = isConnected
    guard let event = tracker.update(isSatisfied: path.status == .satisfied, path: path) else {
      return
    }
    pathGeneration += 1
    eventSubject.send(event)
    if event == .available, !wasConnected {
      onConnect?()
    }
  }
}

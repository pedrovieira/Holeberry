import Combine
import HoleberryCore

/// Test double for `NetworkReachabilityMonitoring` that sends events on demand.
@MainActor
public final class MockNetworkReachabilityMonitor: NetworkReachabilityMonitoring {
  public private(set) var isConnected: Bool
  public private(set) var pathGeneration = 0
  public var events: AnyPublisher<NetworkPathEvent, Never> { eventSubject.eraseToAnyPublisher() }

  private let eventSubject = PassthroughSubject<NetworkPathEvent, Never>()

  public init(isConnected: Bool = true) {
    self.isConnected = isConnected
  }

  /// Sets `isConnected` to `event == .available`, adds one to `pathGeneration`, then sends.
  public func send(_ event: NetworkPathEvent) {
    isConnected = event == .available
    pathGeneration += 1
    eventSubject.send(event)
  }
}

import Combine

public enum NetworkPathEvent: Equatable, Sendable {
  /// The path stopped being satisfied.
  case lost
  /// The path became satisfied, or changed to a different satisfied path, for example a new Wi-Fi network.
  case available
}

/// The single network-state source for periodic network work. "Connected" means that an interface is up, not that a
/// server answers.
@MainActor
public protocol NetworkReachabilityMonitoring: AnyObject {
  var isConnected: Bool { get }
  /// Increases by one for each event, before the event is sent.
  var pathGeneration: Int { get }
  var events: AnyPublisher<NetworkPathEvent, Never> { get }
}

extension NetworkReachabilityMonitoring {
  /// True when the network was lost or changed after `generation` was read, so a failed request says nothing about
  /// the server.
  func wasInterrupted(since generation: Int) -> Bool {
    !isConnected || pathGeneration != generation
  }
}

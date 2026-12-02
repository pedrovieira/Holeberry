import Combine
import Foundation

/// Read-only view of the configured servers.
@MainActor
public protocol ServerCatalog {
  var servers: [ServerConfig] { get }
  var serversPublisher: Published<[ServerConfig]>.Publisher { get }
  func displayLabel(for id: UUID) -> String?
}

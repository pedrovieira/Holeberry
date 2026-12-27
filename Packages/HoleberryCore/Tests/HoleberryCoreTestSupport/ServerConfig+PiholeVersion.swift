import Foundation
import HoleberryCore

extension ServerConfig {
  public init(
    id: UUID = UUID(),
    label: String? = nil,
    icon: String? = nil,
    url: String,
    version: PiholeVersion,
    connectionRevision: UUID? = nil,
    trust: ServerTrust? = nil
  ) {
    self.init(
      id: id,
      label: label,
      icon: icon,
      url: url,
      kind: .pihole(version),
      connectionRevision: connectionRevision,
      trust: trust
    )
  }

  public var version: PiholeVersion {
    switch kind {
    case .pihole(let version):
      return version
    }
  }
}

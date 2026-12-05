import Foundation

/// The saved TLS trust decision for one server.
///
/// `.system` records that the system trusted the certificate when the server was
/// probed. `.pinned` records the leaf SHA-256 the system rejected. A missing
/// value means the server has not been probed yet; plain-HTTP servers stay
/// missing because they have no TLS layer.
public enum ServerTrust: Codable, Equatable, Sendable {
  case system
  case pinned(sha256: String)

  /// The pin a URL session must enforce, if any.
  var pinnedCertificateSHA256: String? {
    guard case .pinned(let sha256) = self else { return nil }
    return sha256
  }

  private enum CodingKeys: String, CodingKey {
    case kind
    case sha256
  }

  private enum Kind: String, Codable {
    case system
    case pinned
  }

  public init(from decoder: any Decoder) throws {
    let container = try decoder.container(keyedBy: CodingKeys.self)
    switch try container.decode(Kind.self, forKey: .kind) {
    case .system:
      self = .system
    case .pinned:
      self = .pinned(sha256: try container.decode(String.self, forKey: .sha256))
    }
  }

  public func encode(to encoder: any Encoder) throws {
    var container = encoder.container(keyedBy: CodingKeys.self)
    switch self {
    case .system:
      try container.encode(Kind.system, forKey: .kind)
    case .pinned(let sha256):
      try container.encode(Kind.pinned, forKey: .kind)
      try container.encode(sha256, forKey: .sha256)
    }
  }
}

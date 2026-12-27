import Foundation

/// The product a server runs, saved as a single string.
/// The saved strings are part of the stored format and must not change.
public enum ServerKind: Codable, Equatable, Sendable {
  case pihole(PiholeVersion)

  public init(from decoder: any Decoder) throws {
    let container = try decoder.singleValueContainer()
    let rawValue = try container.decode(String.self)
    guard let version = PiholeVersion(rawValue: rawValue) else {
      throw DecodingError.dataCorruptedError(
        in: container,
        debugDescription: "Unknown server kind"
      )
    }
    self = .pihole(version)
  }

  public func encode(to encoder: any Encoder) throws {
    var container = encoder.singleValueContainer()
    switch self {
    case .pihole(let version):
      try container.encode(version.rawValue)
    }
  }
}

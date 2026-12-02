import Defaults
import Foundation

public enum ServerVersion: String, Codable, Sendable, CaseIterable {
  case v5
  case v6

  public var displayName: String {
    switch self {
    case .v5: return "Pi-hole v5"
    case .v6: return "Pi-hole v6"
    }
  }
}

public struct ServerConfig: Codable, Identifiable, Equatable, Sendable {
  public let id: UUID
  public var label: String?
  public var icon: String?
  public var url: String
  public var version: ServerVersion
  /// Non-secret credential revision used to reject stale fetches.
  /// Nil in configurations saved before revisions were added.
  public var connectionRevision: UUID?

  public init(
    id: UUID = UUID(),
    label: String? = nil,
    icon: String? = nil,
    url: String,
    version: ServerVersion,
    connectionRevision: UUID? = nil
  ) {
    self.id = id
    self.label = label
    self.icon = icon
    self.url = url
    self.version = version
    self.connectionRevision = connectionRevision
  }

  /// The saved label when nonblank, otherwise the hostname, otherwise the URL.
  public var displayName: String {
    if let label, !label.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
      return label
    }
    return url.hostname ?? url
  }

  /// Returns the URL when it has an http(s) scheme and a non-empty host.
  ///
  /// This is the single rule shared by the connection form and the client
  /// factory, so the form rejects exactly what the factory rejects.
  public static func validatedURL(_ string: String) -> URL? {
    guard let url = URL(string: string),
      let scheme = url.scheme?.lowercased(),
      scheme == "http" || scheme == "https",
      let host = url.host,
      !host.isEmpty
    else {
      return nil
    }
    return url
  }

  /// Strips Pi-hole admin paths from the path only, never from the host.
  ///
  /// Trims surrounding whitespace and newlines, then removes the first matching
  /// suffix of `/admin/login/`, `/admin/login`, `/admin/`, `/admin`, or `/` when
  /// the string parses into components with a host. Matching uses the
  /// percent-encoded path so existing encoding is preserved. Strings without a
  /// host are returned trimmed and unchanged.
  public static func normalizedURL(_ string: String) -> String {
    let trimmed = string.trimmingCharacters(in: .whitespacesAndNewlines)
    guard var components = URLComponents(string: trimmed), components.host?.isEmpty == false else {
      return trimmed
    }

    let suffixes = ["/admin/login/", "/admin/login", "/admin/", "/admin", "/"]
    for suffix in suffixes where components.percentEncodedPath.hasSuffix(suffix) {
      components.percentEncodedPath = String(components.percentEncodedPath.dropLast(suffix.count))
      break
    }
    return components.string ?? trimmed
  }

  /// Compares connection settings and credential revision, ignoring display metadata.
  public func hasSameConnection(as other: ServerConfig) -> Bool {
    id == other.id && url == other.url && version == other.version
      && connectionRevision == other.connectionRevision
  }

  public static func == (lhs: ServerConfig, rhs: ServerConfig) -> Bool {
    lhs.id == rhs.id
  }
}

extension ServerConfig: Defaults.Serializable {}

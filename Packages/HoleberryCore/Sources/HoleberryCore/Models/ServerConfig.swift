import Defaults
import Foundation

public enum ServerVersion: String, Codable, Sendable, CaseIterable {
  case v5
  case v6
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
  /// The saved TLS trust decision. Nil until the server has been probed; legacy
  /// servers and plain-HTTP servers stay nil.
  public var trust: ServerTrust?

  public init(
    id: UUID = UUID(),
    label: String? = nil,
    icon: String? = nil,
    url: String,
    version: ServerVersion,
    connectionRevision: UUID? = nil,
    trust: ServerTrust? = nil
  ) {
    self.id = id
    self.label = label
    self.icon = icon
    self.url = url
    self.version = version
    self.connectionRevision = connectionRevision
    self.trust = trust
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

  /// Returns the Pi-hole server base URL for a pasted web-UI address.
  ///
  /// Delegates to `PiholeURLNormalizer`, which trims surrounding whitespace,
  /// drops the first `/admin` path segment and everything after it, removes
  /// trailing slashes and any query or fragment, and never changes the host.
  public static func normalizedURL(_ string: String) -> String {
    PiholeURLNormalizer.normalizedURL(string)
  }

  /// Resolves the URL an edit saves: an input that matches the stored URL after
  /// trimming surrounding whitespace keeps the stored URL verbatim; anything
  /// else is normalized. The edit sheet and the lifecycle coordinator share
  /// this rule.
  public static func resolvedEditURL(_ input: String, current: String) -> String {
    let trimmed = input.trimmingCharacters(in: .whitespacesAndNewlines)
    return trimmed == current ? current : normalizedURL(input)
  }

  /// Whether an edit would store a different URL. The edit sheet probes only
  /// when this returns true.
  public static func editChangesURL(_ input: String, current: String) -> Bool {
    resolvedEditURL(input, current: current) != current
  }

  /// Compares connection settings, credential revision, and TLS trust state,
  /// ignoring display metadata.
  public func hasSameConnection(as other: ServerConfig) -> Bool {
    id == other.id && url == other.url && version == other.version
      && connectionRevision == other.connectionRevision
      && trust == other.trust
  }

  public static func == (lhs: ServerConfig, rhs: ServerConfig) -> Bool {
    lhs.id == rhs.id
  }
}

extension ServerConfig: Defaults.Serializable {}

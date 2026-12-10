import Foundation

/// How the connection form was opened.
public enum ConnectionFormMode: Identifiable, Equatable, Sendable {
  case add(prefillURL: String? = nil)
  case edit(ServerConfig, prefillURL: String? = nil)
  case reauthenticate(ServerConfig)

  public var id: String {
    switch self {
    case .add: return "add"
    case .edit: return "edit"
    case .reauthenticate: return "reauthenticate"
    }
  }

  /// URL the form shows when it opens.
  public var prefillURL: String {
    switch self {
    case .add(let prefill): return prefill ?? ""
    case .edit(let config, let prefill): return prefill ?? config.url
    case .reauthenticate(let config): return config.url
    }
  }

  /// The saved server in edit mode; nil otherwise.
  public var editingServer: ServerConfig? {
    if case .edit(let config, _) = self { return config }
    return nil
  }

  public var existingLabel: String? {
    switch self {
    case .edit(let config, _): return config.label
    case .reauthenticate(let config): return config.label
    case .add: return nil
    }
  }

  public var existingIcon: String? {
    if case .edit(let config, _) = self { return config.icon }
    return nil
  }

  /// Whether the form treats the server as having a stored credential.
  ///
  /// Add and re-auth always enable the field. Edit asks `read` for the edited
  /// server, and a missing credential means the server is password-less.
  public func hasStoredCredential(using read: (UUID) -> Bool) -> Bool {
    guard let editingServer else { return true }
    return read(editingServer.id)
  }
}

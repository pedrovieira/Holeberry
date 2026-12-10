import Foundation

/// Pure rules for the connection form. No storage, no network.
public enum ConnectionFormRules {
  /// Hard cap for the instance label.
  public static let labelMaxLength = 20

  public static func isValidURL(_ string: String) -> Bool {
    ServerConfig.validatedURL(ServerConfig.normalizedURL(string)) != nil
  }

  public static func hasURLError(url: String, isCreating: Bool) -> Bool {
    !isCreating && !url.isEmpty && !isValidURL(url)
  }

  // swiftlint:disable:next function_parameter_count
  public static func canSubmit(
    mode: ConnectionFormMode,
    url: String,
    credential: String,
    label: String,
    icon: String,
    isCreating: Bool
  ) -> Bool {
    let trimmedURL = url.trimmingCharacters(in: .whitespaces)
    let baseValid = !trimmedURL.isEmpty && isValidURL(url) && !isCreating

    switch mode {
    case .add, .reauthenticate:
      // Empty credential = password-less; validated on connect.
      return baseValid
    case .edit:
      let labelChanged = label != (mode.existingLabel ?? "")
      let iconChanged = icon != (mode.existingIcon ?? "")
      let savedURL = mode.editingServer?.url ?? mode.prefillURL
      let urlChanged = url.trimmingCharacters(in: .whitespacesAndNewlines) != savedURL
      return baseValid && (labelChanged || iconChanged || urlChanged || !credential.isEmpty)
    }
  }

  /// The label sent on add or edit: a blank field uses the generated label.
  public static func submittedLabel(typed: String, generated: String) -> String {
    let isLabelEmpty = typed.trimmingCharacters(in: .whitespaces).isEmpty
    return String((isLabelEmpty ? generated : typed).prefix(labelMaxLength))
  }

  /// The label sent on re-auth. A nil existing label stays nil.
  public static func reauthLabel(typed: String, existing: String?) -> String? {
    if typed.isEmpty {
      return existing.map { String($0.prefix(labelMaxLength)) }
    }
    return String(typed.prefix(labelMaxLength))
  }

  /// The icon name to save; an empty field means no icon.
  public static func icon(_ name: String) -> String? {
    name.isEmpty ? nil : name
  }

  /// The Pi-hole web UI URL for a server base URL.
  public static func webUIURL(_ url: String) -> String {
    ServerConfig.normalizedURL(url) + "/admin"
  }
}

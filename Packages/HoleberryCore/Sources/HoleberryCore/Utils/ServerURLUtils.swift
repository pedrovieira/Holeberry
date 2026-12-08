import Foundation

/// URL rules shared by the connection form and the server lifecycle.
public enum ServerURLUtils {
  /// Resolves the URL an edit saves: an input that matches the stored URL after
  /// trimming surrounding whitespace keeps the stored URL verbatim; anything
  /// else is normalized. The edit sheet and the lifecycle coordinator share
  /// this rule.
  public static func resolvedEditURL(_ input: String, current: String) -> String {
    let trimmed = input.trimmingCharacters(in: .whitespacesAndNewlines)
    return trimmed == current ? current : ServerConfig.normalizedURL(input)
  }

  /// Whether an edit would store a different URL. The edit sheet probes only
  /// when this returns true.
  public static func editChangesURL(_ input: String, current: String) -> Bool {
    resolvedEditURL(input, current: current) != current
  }

  /// Returns `url` with its scheme changed from http to https, keeping host,
  /// port, and path. Nil when `url` is not a valid http URL.
  public static func httpsURL(for url: String) -> String? {
    guard let validURL = ServerConfig.validatedURL(url),
      validURL.scheme?.lowercased() == "http",
      var components = URLComponents(url: validURL, resolvingAgainstBaseURL: false)
    else {
      return nil
    }
    components.scheme = "https"
    return components.string
  }
}

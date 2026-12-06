import Foundation

@testable import HoleberryCore

/// One disposable Pi-hole lane.
enum IntegrationTarget: String, CaseIterable, Sendable {
  case v5
  case v5Legacy = "v5-legacy"
  case v6
  case v6Open = "v6-open"

  var version: ServerVersion {
    isV5 ? .v5 : .v6
  }

  /// Both v5 lanes use the legacy static-token web API.
  var isV5: Bool {
    self == .v5 || self == .v5Legacy
  }

  var container: ContainerService {
    switch self {
    case .v5:
      return .v5
    case .v5Legacy:
      return .v5Legacy
    case .v6:
      return .v6
    case .v6Open:
      return .v6Open
    }
  }

  var isPasswordless: Bool {
    self == .v6Open
  }
}

enum IntegrationEnvironmentError: Error, LocalizedError, Equatable {
  case invalidURLOverride(key: String, value: String)
  case invalidHTTPSURLOverride(key: String, value: String)

  var errorDescription: String? {
    switch self {
    case .invalidURLOverride(let key, let value):
      return "\(key) must be an absolute HTTP or HTTPS URL with a host; got '\(value)'."
    case .invalidHTTPSURLOverride(let key, let value):
      return "\(key) must be an absolute HTTPS URL with a host; got '\(value)'."
    }
  }
}

enum IntegrationLaneError: Error, LocalizedError, Equatable {
  case unknownLane(name: String, valid: [String])

  var errorDescription: String? {
    switch self {
    case .unknownLane(let name, let valid):
      return "Unknown lane in HOLEBERRY_INTEGRATION_TARGETS: \(name). Valid: \(valid.joined(separator: ", "))."
    }
  }
}

/// Local container settings shared by the integration suite.
///
/// The suite is opt-in: a plain `swift test` compiles this target and skips it.
enum IntegrationEnvironment {
  static let optInKey = "HOLEBERRY_INTEGRATION"
  static let targetsKey = "HOLEBERRY_INTEGRATION_TARGETS"
  static let v5BaseURL = URL(string: "http://127.0.0.1:18085")!
  static let v5LegacyBaseURL = URL(string: "http://127.0.0.1:18088")!
  static let v6BaseURL = URL(string: "http://127.0.0.1:18086")!
  static let v6HTTPSBaseURL = URL(string: "https://127.0.0.1:18443")!
  static let v6OpenBaseURL = URL(string: "http://127.0.0.1:18087")!
  static let v6HTTPSURLKey = "HOLEBERRY_V6_HTTPS_URL"
  static let v6Password = "holeberry-integration"

  static var isEnabled: Bool {
    ProcessInfo.processInfo.environment[optInKey] == "1"
  }

  /// Parses a comma-separated lane selection. Empty and `all` select every lane.
  static func parseSelection(_ raw: String?) throws -> [IntegrationTarget] {
    let trimmed = raw?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
    if trimmed.isEmpty || trimmed == "all" {
      return IntegrationTarget.allCases
    }

    let valid = IntegrationTarget.allCases.map { $0.rawValue }
    var selected = Set<IntegrationTarget>()
    for name in trimmed.split(separator: ",") {
      let lane = name.trimmingCharacters(in: .whitespacesAndNewlines)
      guard let target = IntegrationTarget(rawValue: lane) else {
        throw IntegrationLaneError.unknownLane(name: lane, valid: valid)
      }
      selected.insert(target)
    }
    if selected.isEmpty {
      throw IntegrationLaneError.unknownLane(name: trimmed, valid: valid)
    }
    return IntegrationTarget.allCases.filter { selected.contains($0) }
  }

  /// The selected lanes, or none when the value is invalid. Used at discovery.
  static func selected(
    environment: [String: String] = ProcessInfo.processInfo.environment
  ) -> [IntegrationTarget] {
    (try? parseSelection(environment[targetsKey])) ?? []
  }

  static func validateSelection(
    environment: [String: String] = ProcessInfo.processInfo.environment
  ) throws {
    _ = try parseSelection(environment[targetsKey])
  }

  static let selectedTargets: [IntegrationTarget] = selected()

  static func isSelected(_ target: IntegrationTarget) -> Bool {
    selectedTargets.contains(target)
  }

  static func baseURL(
    for target: IntegrationTarget,
    environment: [String: String] = ProcessInfo.processInfo.environment
  ) throws -> URL {
    let key: String
    let fallback: URL
    switch target {
    case .v5:
      key = "HOLEBERRY_V5_URL"
      fallback = v5BaseURL
    case .v5Legacy:
      key = "HOLEBERRY_V5_LEGACY_URL"
      fallback = v5LegacyBaseURL
    case .v6:
      key = "HOLEBERRY_V6_URL"
      fallback = v6BaseURL
    case .v6Open:
      key = "HOLEBERRY_V6_OPEN_URL"
      fallback = v6OpenBaseURL
    }

    guard let raw = environment[key] else {
      return fallback
    }
    guard let url = URL(string: raw),
      let scheme = url.scheme?.lowercased(),
      ["http", "https"].contains(scheme),
      let host = url.host, !host.isEmpty
    else {
      throw IntegrationEnvironmentError.invalidURLOverride(key: key, value: raw)
    }
    return url
  }

  /// The v6 container's self-signed HTTPS endpoint, with its own override key.
  static func v6HTTPSURL(
    environment: [String: String] = ProcessInfo.processInfo.environment
  ) throws -> URL {
    guard let raw = environment[v6HTTPSURLKey] else {
      return v6HTTPSBaseURL
    }
    guard let url = URL(string: raw),
      url.scheme?.lowercased() == "https",
      let host = url.host, !host.isEmpty
    else {
      throw IntegrationEnvironmentError.invalidHTTPSURLOverride(key: v6HTTPSURLKey, value: raw)
    }
    return url
  }

  /// `Containers/compose.yml`, resolved from this support file's location.
  static var composeFile: URL {
    URL(fileURLWithPath: #filePath)
      .deletingLastPathComponent()  // Support
      .deletingLastPathComponent()  // HoleberryCoreIntegrationTests
      .appendingPathComponent("Containers/compose.yml")
  }
}

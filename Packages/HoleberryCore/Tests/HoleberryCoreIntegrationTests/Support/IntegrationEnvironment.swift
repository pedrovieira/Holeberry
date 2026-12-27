import CryptoKit
import Foundation

@testable import HoleberryCore

/// One disposable Pi-hole lane.
enum IntegrationTarget: String, CaseIterable, Sendable {
  case v5
  case v5Legacy = "v5-legacy"
  case v6
  case v6Open = "v6-open"

  var version: PiholeVersion {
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
  case certificateFileUnavailable(path: String)
  case certificateFileMalformed(path: String)
  case containerRestartFailed(status: Int32, output: String)

  var errorDescription: String? {
    switch self {
    case .invalidURLOverride(let key, let value):
      return "\(key) must be an absolute HTTP or HTTPS URL with a host; got '\(value)'."
    case .invalidHTTPSURLOverride(let key, let value):
      return "\(key) must be an absolute HTTPS URL with a host; got '\(value)'."
    case .certificateFileUnavailable(let path):
      return "Could not read or write the TLS fixture at \(path); run `just integration-up` from the repository root."
    case .certificateFileMalformed(let path):
      return "The TLS fixture at \(path) has no valid CERTIFICATE block."
    case .containerRestartFailed(let status, let output):
      let detail = output.trimmingCharacters(in: .whitespacesAndNewlines)
      return "docker compose restart pihole-v6-tls failed with status \(status)"
        + (detail.isEmpty ? "." : ": \(detail)")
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
  static let v6HTTPSBaseURL = URL(string: "https://127.0.0.1:18444")!
  static let v6RedirectBaseURL = URL(string: "https://127.0.0.1:18445")!
  static let v6OpenBaseURL = URL(string: "http://127.0.0.1:18087")!
  static let v6TwoFactorBaseURL = URL(string: "http://127.0.0.1:18090")!
  static let v6HTTPSURLKey = "HOLEBERRY_V6_HTTPS_URL"
  static let v6Password = "holeberry-integration"
  static let v6TwoFactorAppPassword = "Z7BnsrMMxNb8P2WrzwlskTO2RhpWTCS1vbekFu1+hZo="
  /// Compose project name from `Containers/compose.yml`; the justfile relies on
  /// the same name, so the rotation helper addresses the same containers.
  static let composeProjectName = "holeberry-integration"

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

  /// The selected v5 lanes; every v5-only integration case uses this list.
  static let v5Targets: [IntegrationTarget] = selectedTargets.filter(\.isV5)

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

  /// `Containers/tls`, where `just integration-up` generates the certificates.
  static var tlsDirectory: URL {
    composeFile.deletingLastPathComponent().appendingPathComponent("tls")
  }

  /// The exact-fingerprint and rotation scenarios describe the generated local
  /// certificates only, so they skip when the HTTPS URL points elsewhere.
  static var usesGeneratedCertificates: Bool {
    ProcessInfo.processInfo.environment[v6HTTPSURLKey] == nil
  }

  /// Reads the first CERTIFICATE block of a PEM and returns its lowercase hex
  /// SHA-256 fingerprint. `ServerTrustEvaluator` hashes the DER bytes the same
  /// way; this computes them independently from the fixture file.
  static func certificateFingerprint(named fileName: String) throws -> String {
    try certificateFingerprint(at: tlsDirectory.appendingPathComponent(fileName))
  }

  static func certificateFingerprint(at url: URL) throws -> String {
    let pem: String
    do {
      pem = try String(contentsOf: url, encoding: .utf8)
    } catch {
      throw IntegrationEnvironmentError.certificateFileUnavailable(path: url.path)
    }

    let beginMarker = "-----BEGIN CERTIFICATE-----"
    let endMarker = "-----END CERTIFICATE-----"
    guard let begin = pem.range(of: beginMarker),
      let end = pem.range(of: endMarker, range: begin.upperBound..<pem.endIndex)
    else {
      throw IntegrationEnvironmentError.certificateFileMalformed(path: url.path)
    }

    let base64 = String(pem[begin.upperBound..<end.lowerBound])
      .components(separatedBy: .whitespacesAndNewlines)
      .joined()
    guard let der = Data(base64Encoded: base64) else {
      throw IntegrationEnvironmentError.certificateFileMalformed(path: url.path)
    }
    return SHA256.hash(data: der)
      .map { String(format: "%02x", $0) }
      .joined()
  }

  /// Copies a generated certificate over the active PEM, restarts the TLS
  /// container, and waits until it serves the expected fingerprint.
  @MainActor
  static func activateTLSCertificate(
    named fileName: String,
    expectedFingerprint: String,
    environment: [String: String] = ProcessInfo.processInfo.environment
  ) async throws {
    let source = tlsDirectory.appendingPathComponent(fileName)
    let destination = tlsDirectory.appendingPathComponent("tls.pem")
    let pem: Data
    do {
      pem = try Data(contentsOf: source)
    } catch {
      throw IntegrationEnvironmentError.certificateFileUnavailable(path: source.path)
    }
    do {
      try pem.write(to: destination, options: .atomic)
    } catch {
      throw IntegrationEnvironmentError.certificateFileUnavailable(path: destination.path)
    }

    try restartTLSContainer()

    let url = try v6HTTPSURL(environment: environment)
    let probe = ConcreteCertificateProbe()
    try await pollUntil(
      timeout: .seconds(90),
      interval: .seconds(1),
      description: "the TLS lane serves \(fileName)"
    ) {
      // The restart briefly closes the port; keep polling until it is back.
      guard let fingerprint = try? await probe.untrustedCertificateSHA256(for: url) else {
        return false
      }
      return fingerprint == expectedFingerprint
    }
  }

  /// Restarts only the TLS service so FTL re-reads `webserver.tls.cert`.
  @MainActor
  private static func restartTLSContainer() throws {
    let process = Process()
    process.executableURL = URL(fileURLWithPath: "/usr/bin/env")
    process.arguments = [
      "docker", "compose",
      "--project-name", composeProjectName,
      "--file", composeFile.path,
      "restart", "pihole-v6-tls"
    ]
    process.environment = dockerEnvironment
    let stderr = Pipe()
    process.standardError = stderr
    process.standardOutput = FileHandle.nullDevice

    do {
      try process.run()
    } catch {
      throw IntegrationEnvironmentError.containerRestartFailed(
        status: -1,
        output: error.localizedDescription
      )
    }
    let output =
      String(
        data: stderr.fileHandleForReading.readDataToEndOfFile(),
        encoding: .utf8
      ) ?? ""
    process.waitUntilExit()
    guard process.terminationStatus == 0 else {
      throw IntegrationEnvironmentError.containerRestartFailed(
        status: process.terminationStatus,
        output: output
      )
    }
  }

  /// Xcode test runs can start with a minimal PATH that omits Homebrew and
  /// OrbStack, so `/usr/bin/env docker` searches the same fallbacks as
  /// `ContainerCLI`.
  private static var dockerEnvironment: [String: String] {
    var environment = ProcessInfo.processInfo.environment
    var paths = (environment["PATH"] ?? "")
      .split(separator: ":")
      .map(String.init)
    for fallback in [
      "/opt/homebrew/bin",
      "/usr/local/bin",
      "\(NSHomeDirectory())/.orbstack/bin",
      "\(NSHomeDirectory())/.docker/bin"
    ] where !paths.contains(fallback) {
      paths.append(fallback)
    }
    environment["PATH"] = paths.joined(separator: ":")
    return environment
  }
}

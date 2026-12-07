import Foundation
import Subprocess

/// A failed `docker compose exec` call.
struct ContainerCommandError: Error, LocalizedError, CustomStringConvertible, CustomDebugStringConvertible {
  let service: String
  let arguments: [String]
  let status: String
  let output: String

  var errorDescription: String? {
    let command = (["docker", "compose", "exec", service] + arguments).joined(separator: " ")
    let detail = output.trimmingCharacters(in: .whitespacesAndNewlines)
    return "\(command) failed with \(status)\(detail.isEmpty ? "" : ": \(detail.prefix(2_000))")"
  }

  var description: String {
    errorDescription ?? "Container command failed."
  }

  var debugDescription: String {
    description
  }
}

/// The disposable Pi-hole services from `Containers/compose.yml`.
enum ContainerService: String, Sendable {
  case v5 = "pihole-v5"
  case v5Legacy = "pihole-v5-legacy"
  case v6 = "pihole-v6"
  case v6TLS = "pihole-v6-tls"
  case v6Open = "pihole-v6-open"
}

private struct APISession: Decodable {
  let id: Int
  let valid: Bool
  let currentSession: Bool

  enum CodingKeys: String, CodingKey {
    case id, valid
    case currentSession = "current_session"
  }
}

private struct APISessionsResponse: Decodable {
  let sessions: [APISession]
}

/// Runs Pi-hole CLI commands inside the integration containers.
///
/// Some prerequisites and side-effect assertions need the Pi-hole CLI, which is
/// not reachable through the app's API.
@MainActor
struct ContainerCLI {
  private static let outputLimit = 1 << 20

  let composeFile: URL

  init(composeFile: URL = IntegrationEnvironment.composeFile) {
    self.composeFile = composeFile
  }

  /// Xcode test runs can start with a minimal PATH that omits Homebrew and
  /// OrbStack, so search the usual Docker locations as well.
  private static var subprocessEnvironment: Subprocess.Environment {
    let fallbacks = [
      "/opt/homebrew/bin",
      "/usr/local/bin",
      "\(NSHomeDirectory())/.orbstack/bin",
      "\(NSHomeDirectory())/.docker/bin"
    ]
    var parts = (ProcessInfo.processInfo.environment["PATH"] ?? "")
      .split(separator: ":")
      .map(String.init)
    for path in fallbacks where !parts.contains(path) {
      parts.append(path)
    }
    return Subprocess.Environment.inherit.updating(["PATH": parts.joined(separator: ":")])
  }

  @discardableResult
  func run(
    _ service: ContainerService,
    _ arguments: String...,
    timeout: Duration = .seconds(180)
  ) async throws -> String {
    try await run(service, arguments: arguments, timeout: timeout)
  }

  @discardableResult
  func run(
    _ service: ContainerService,
    arguments: [String],
    timeout: Duration = .seconds(180)
  ) async throws -> String {
    guard FileManager.default.fileExists(atPath: composeFile.path) else {
      throw ContainerCommandError(
        service: service.rawValue,
        arguments: arguments,
        status: "missing compose file",
        output: composeFile.path
      )
    }

    let command =
      ["compose", "--file", composeFile.path, "exec", "-T", service.rawValue] + arguments

    return try await withThrowingTaskGroup(of: String.self) { group in
      group.addTask {
        do {
          let result = try await Subprocess.run(
            .name("docker"),
            arguments: Arguments(command),
            environment: Self.subprocessEnvironment,
            output: .string(limit: Self.outputLimit),
            error: .string(limit: Self.outputLimit)
          )
          guard result.terminationStatus.isSuccess else {
            throw ContainerCommandError(
              service: service.rawValue,
              arguments: arguments,
              status: String(describing: result.terminationStatus),
              output: result.standardError.isEmpty ? result.standardOutput : result.standardError
            )
          }
          return result.standardOutput
        } catch let error as ContainerCommandError {
          throw error
        } catch {
          throw ContainerCommandError(
            service: service.rawValue,
            arguments: arguments,
            status: "launch failure",
            output: String(describing: error)
          )
        }
      }

      group.addTask {
        try await Task.sleep(for: timeout)
        throw ContainerCommandError(
          service: service.rawValue,
          arguments: arguments,
          status: "timeout",
          output: "timed out"
        )
      }

      do {
        guard let output = try await group.next() else {
          throw ContainerCommandError(
            service: service.rawValue,
            arguments: arguments,
            status: "no result",
            output: ""
          )
        }
        group.cancelAll()
        return output
      } catch {
        group.cancelAll()
        throw error
      }
    }
  }

  /// Reads live v6 API sessions with an independent admin observer.
  /// Excludes the observer's own session from the returned IDs.
  func activeAPISessionIDs(_ service: ContainerService) async throws -> Set<Int> {
    let output = try await runAdminAPI(service, method: "GET", path: "auth/sessions")
    let response = try JSONDecoder().decode(APISessionsResponse.self, from: Data(output.utf8))
    return Set(response.sessions.filter { $0.valid && !$0.currentSession }.map(\.id))
  }

  /// Revokes one app session using an independent admin session.
  func revokeAPISession(_ id: Int, on service: ContainerService) async throws -> String {
    try await runAdminAPI(
      service,
      method: "DELETE",
      path: "auth/session/\(id)",
      arguments: ["--output", "/dev/null", "--write-out", "%{http_code}"]
    )
  }

  /// FTL 6.9 restricts session management to admin authentication. Use the
  /// container's fixture password instead of Pi-hole's restricted CLI password.
  private func runAdminAPI(
    _ service: ContainerService,
    method: String,
    path: String,
    arguments: [String] = []
  ) async throws -> String {
    let script = """
      set -eu
      api_url='http://127.0.0.1/api/'
      api_curl() {
        curl --fail --silent --show-error --connect-timeout 5 --max-time 15 "$@"
      }
      payload=$(jq -n --arg password "$FTLCONF_webserver_api_password" '{password: $password}')
      auth=$(api_curl --request POST "${api_url}auth" \
        --header 'Content-Type: application/json' --data "$payload")
      sid=$(printf '%s' "$auth" | jq --exit-status --raw-output \
        '.session | select(.valid == true) | .sid // ""')
      trap 'if [ -n "$sid" ]; then
        api_curl --request DELETE "${api_url}auth" --header "sid: $sid" --output /dev/null
      fi' EXIT
      method=$1
      path=$2
      shift 2
      api_curl --request "$method" "${api_url}${path}" --header "sid: $sid" "$@"
      """
    return try await run(
      service,
      arguments: ["sh", "-c", script, "holeberry-admin-api", method, path]
        + arguments
    )
  }

  /// Reads the initialized v5 web password, which is also the legacy API token.
  func v5Token(on service: ContainerService = .v5) async throws -> String {
    let output = try await run(
      service,
      "sh",
      "-c",
      "grep -m1 '^WEBPASSWORD=' /etc/pihole/setupVars.conf"
    )
    guard
      let line = output.split(whereSeparator: \.isNewline).first,
      let separator = line.firstIndex(of: "=")
    else {
      throw ContainerCommandError(
        service: service.rawValue,
        arguments: ["token"],
        status: "invalid output",
        output: "WEBPASSWORD is missing from setupVars.conf"
      )
    }
    let token = line[line.index(after: separator)...].trimmingCharacters(in: .whitespaces)
    guard !token.isEmpty else {
      throw ContainerCommandError(
        service: service.rawValue,
        arguments: ["token"],
        status: "invalid output",
        output: "WEBPASSWORD is empty in setupVars.conf"
      )
    }
    return token
  }
}

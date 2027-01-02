import Foundation
import Subprocess
import System

/// The exit code and error output of a command.
public struct CommandResult: Equatable, Sendable {
  public let exitCode: Int32
  public let errorText: String

  public init(exitCode: Int32, errorText: String) {
    self.exitCode = exitCode
    self.errorText = errorText
  }
}

/// Runs a command and collects its exit code and error output.
public protocol CommandRunning: Sendable {
  func run(_ executable: URL, arguments: [String]) async throws -> CommandResult
}

struct LiveCommandRunner: CommandRunning {
  private static let errorLimit = 1024 * 1024

  func run(_ executable: URL, arguments: [String]) async throws -> CommandResult {
    let result = try await Subprocess.run(
      .path(FilePath(executable.path)),
      arguments: Arguments(arguments),
      output: .discarded,
      error: .string(limit: Self.errorLimit)
    )
    let exitCode: Int32
    switch result.terminationStatus {
    case .exited(let code):
      exitCode = Int32(code)
    case .signaled(let signal):
      exitCode = Int32(signal)
    }
    return CommandResult(exitCode: exitCode, errorText: result.standardError)
  }
}

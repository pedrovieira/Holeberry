import Foundation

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
  func run(_ executable: URL, arguments: [String]) async throws -> CommandResult {
    let process = Process()
    process.executableURL = executable
    process.arguments = arguments
    process.standardOutput = FileHandle.nullDevice
    process.standardInput = FileHandle.nullDevice
    let errorPipe = Pipe()
    process.standardError = errorPipe
    let state = CommandRunState()
    let readHandle = errorPipe.fileHandleForReading
    return try await withCheckedThrowingContinuation { continuation in
      state.setContinuation(continuation)
      readHandle.readabilityHandler = { handle in
        let data = handle.availableData
        if data.isEmpty {
          handle.readabilityHandler = nil
          state.finishReading()
        } else {
          state.append(data)
        }
      }
      process.terminationHandler = { finished in
        state.finishProcess(exitCode: finished.terminationStatus)
      }
      do {
        try process.run()
        try? errorPipe.fileHandleForWriting.close()
      } catch {
        readHandle.readabilityHandler = nil
        state.fail(error)
      }
    }
  }
}

private final class CommandRunState: @unchecked Sendable {
  private let lock = NSLock()
  private var continuation: CheckedContinuation<CommandResult, any Error>?
  private var errorData = Data()
  private var exitCode: Int32?
  private var didFinishReading = false

  func setContinuation(_ continuation: CheckedContinuation<CommandResult, any Error>) {
    lock.withLock { self.continuation = continuation }
  }

  func append(_ data: Data) {
    lock.withLock { errorData.append(data) }
  }

  func finishReading() {
    lock.withLock {
      didFinishReading = true
      resumeIfDone()
    }
  }

  func finishProcess(exitCode: Int32) {
    lock.withLock {
      self.exitCode = exitCode
      resumeIfDone()
    }
  }

  func fail(_ error: any Error) {
    lock.withLock {
      guard let continuation else { return }
      self.continuation = nil
      continuation.resume(throwing: error)
    }
  }

  private func resumeIfDone() {
    guard let continuation, let exitCode, didFinishReading else { return }
    self.continuation = nil
    let text = String(bytes: errorData, encoding: .utf8) ?? ""
    continuation.resume(returning: CommandResult(exitCode: exitCode, errorText: text))
  }
}

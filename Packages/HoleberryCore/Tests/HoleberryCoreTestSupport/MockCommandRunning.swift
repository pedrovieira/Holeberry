import Foundation
import HoleberryCore

/// Configurable mock implementing `CommandRunning` with stub injection and
/// call tracking.
public final class MockCommandRunning: CommandRunning, @unchecked Sendable {
  private let lock = NSLock()
  private var stub: Result<CommandResult, any Error> = .success(CommandResult(exitCode: 0, errorText: ""))
  private var handler: (@Sendable (URL, [String]) async -> Result<CommandResult, any Error>)?
  private var callCount = 0
  private var lastArgs: (executable: URL, arguments: [String])?

  public init() {}

  public var runStub: Result<CommandResult, any Error> {
    get { lock.withLock { stub } }
    set { lock.withLock { stub = newValue } }
  }

  /// Optional handler; takes precedence over the stub.
  public var runHandler: (@Sendable (URL, [String]) async -> Result<CommandResult, any Error>)? {
    get { lock.withLock { handler } }
    set { lock.withLock { handler = newValue } }
  }

  public var runCallCount: Int {
    lock.withLock { callCount }
  }

  public var runLastArgs: (executable: URL, arguments: [String])? {
    lock.withLock { lastArgs }
  }

  public func run(_ executable: URL, arguments: [String]) async throws -> CommandResult {
    let snapshot = lock.withLock {
      callCount += 1
      lastArgs = (executable, arguments)
      return (handler: handler, stub: stub)
    }
    if let handler = snapshot.handler {
      return try await handler(executable, arguments).get()
    }
    return try snapshot.stub.get()
  }
}

import Foundation

/// Set by a test task once a call returns. Tests wait on it so an
/// implementation that blocks fails an expectation instead of hanging.
@MainActor
public final class CompletionFlag {
  public var isSet = false

  public init() {}
}

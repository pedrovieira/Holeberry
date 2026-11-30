import Foundation

/// Set by a test task once a call returns. Tests wait on it so an
/// implementation that blocks fails an expectation instead of hanging.
@MainActor
final class CompletionFlag {
  var isSet = false
}

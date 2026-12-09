extension Error {
  /// Whether this error means the current task was cancelled. Transport maps
  /// `URLError.cancelled` to `ServerError.network`, so the task state is checked too.
  var isTaskCancellation: Bool { self is CancellationError || Task.isCancelled }
}

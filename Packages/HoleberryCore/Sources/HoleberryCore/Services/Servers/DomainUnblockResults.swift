import Foundation

extension Dictionary where Key == UUID, Value == Result<DomainUnblockOutcome, ServerError> {
  /// Successful outcomes; throws when none succeeded: "No configured Pi-hole instance" when empty,
  /// otherwise the first failure in `order` (saved server order), else "Failed to unblock on all servers".
  public func successfulOutcomes(failureOrder order: [UUID]) throws -> [UUID: DomainUnblockOutcome] {
    if isEmpty { throw ServerError.unknown("No configured Pi-hole instance") }
    let outcomes = compactMapValues { try? $0.get() }
    guard outcomes.isEmpty else { return outcomes }
    // A server deleted mid-run still contributes its failure in saved order.
    for id in order {
      if case .failure(let error)? = self[id] { throw error }
    }
    throw ServerError.unknown("Failed to unblock on all servers")
  }
}

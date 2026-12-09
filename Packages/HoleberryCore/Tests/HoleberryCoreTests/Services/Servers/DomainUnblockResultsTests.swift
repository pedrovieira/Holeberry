import Foundation
import Testing

@testable import HoleberryCore

@Suite("Domain unblock results")
struct DomainUnblockResultsTests {
  private let first = UUID()
  private let second = UUID()

  @Test func emptyResultsReportNoConfiguredInstance() {
    let results: [UUID: Result<DomainUnblockOutcome, ServerError>] = [:]

    #expect(throws: ServerError.unknown("No configured Pi-hole instance")) {
      try results.successfulOutcomes(failureOrder: [])
    }
  }

  @Test func allFailuresThrowTheFirstInSavedOrder() {
    let results: [UUID: Result<DomainUnblockOutcome, ServerError>] = [
      first: .failure(.network("first")),
      second: .failure(.invalidCredentials)
    ]

    #expect(throws: ServerError.invalidCredentials) {
      try results.successfulOutcomes(failureOrder: [second, first])
    }
  }

  @Test func partialSuccessKeepsOnlySuccessfulOutcomes() throws {
    let results: [UUID: Result<DomainUnblockOutcome, ServerError>] = [
      first: .success(.added),
      second: .failure(.network("offline"))
    ]

    let outcomes = try results.successfulOutcomes(failureOrder: [first, second])

    #expect(outcomes == [first: .added])
  }

  @Test func missingFailureForTheOrderUsesTheFallbackMessage() {
    let results: [UUID: Result<DomainUnblockOutcome, ServerError>] = [
      first: .failure(.network("offline"))
    ]

    #expect(throws: ServerError.unknown("Failed to unblock on all servers")) {
      try results.successfulOutcomes(failureOrder: [second])
    }
  }
}

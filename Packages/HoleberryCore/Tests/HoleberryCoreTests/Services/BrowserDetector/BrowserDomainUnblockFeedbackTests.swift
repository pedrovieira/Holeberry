import Foundation
import Testing

@testable import HoleberryCore

@Suite("Browser domain unblock feedback")
struct BrowserDomainUnblockFeedbackTests {
  private let first = UUID()
  private let second = UUID()

  @Test func allowOnlyGivesAlertAndNoNotification() {
    let result = BrowserDomainUnblockResult(
      outcome: .notBlocked,
      requestedDomain: "example.com",
      candidateDomains: ["example.com", "www.example.com"],
      serverLabels: [first: "Server A"],
      allowedDomains: ["example.com", "www.example.com"])

    let feedback = BrowserDomainUnblockFeedback(result: result)

    #expect(feedback.writtenOutcomes.isEmpty)
    #expect(feedback.failureMessage == nil)
    #expect(feedback.skippedDomains == ["example.com", "www.example.com"])
  }

  @Test func mixedWriteAndSkipGivesBoth() {
    let result = BrowserDomainUnblockResult(
      outcome: .processed,
      requestedDomain: "example.com",
      serverLabels: [first: "Server A"],
      mutations: ["www.example.com": [first: .success(.alreadyPresent(enabled: true))]],
      allowedDomains: ["example.com"])

    let feedback = BrowserDomainUnblockFeedback(result: result)

    #expect(feedback.writtenOutcomes == ["www.example.com": [first: .alreadyPresent(enabled: true)]])
    #expect(feedback.failureMessage == nil)
    #expect(feedback.skippedDomains == ["example.com"])
  }

  @Test func partialFailureNamesFailedServer() {
    let result = BrowserDomainUnblockResult(
      outcome: .processed,
      requestedDomain: "example.com",
      serverLabels: [first: "Server A", second: "Server B"],
      mutations: ["example.com": [first: .success(.added), second: .failure(.invalidCredentials)]])

    let feedback = BrowserDomainUnblockFeedback(result: result)

    #expect(feedback.writtenOutcomes == ["example.com": [first: .added]])
    #expect(feedback.failureMessage == "Server B: \(ServerError.invalidCredentials.localizedDescription)")
    #expect(feedback.skippedDomains.isEmpty)
  }

  @Test func inProgressAndNoServersAreSilent() {
    for outcome in [BrowserDomainUnblockOutcome.inProgress, .noServers] {
      let result = BrowserDomainUnblockResult(
        outcome: outcome,
        requestedDomain: "example.com",
        serverLabels: [first: "Server A"],
        mutations: ["example.com": [first: .success(.added)]],
        allowedDomains: ["example.com"])

      let feedback = BrowserDomainUnblockFeedback(result: result)

      #expect(feedback.writtenOutcomes.isEmpty)
      #expect(feedback.failureMessage == nil)
      #expect(feedback.skippedDomains.isEmpty)
    }
  }

  @Test func failedOutcomeUsesErrorDescription() {
    let result = BrowserDomainUnblockResult(
      outcome: .failed(.network("offline")),
      requestedDomain: "example.com",
      serverLabels: [first: "Server A"],
      mutations: ["example.com": [first: .success(.added)]],
      allowedDomains: ["example.com"])

    let feedback = BrowserDomainUnblockFeedback(result: result)

    #expect(feedback.writtenOutcomes.isEmpty)
    #expect(feedback.failureMessage == ServerError.network("offline").localizedDescription)
    #expect(feedback.skippedDomains.isEmpty)
  }

  @Test func cancelledKeepsWritesOnly() {
    let result = BrowserDomainUnblockResult(
      outcome: .cancelled,
      requestedDomain: "example.com",
      serverLabels: [first: "Server A", second: "Server B"],
      mutations: [
        "example.com": [first: .success(.added), second: .failure(.invalidCredentials)],
        "www.example.com": [first: .success(.renewed)]
      ],
      allowedDomains: ["example.com"])

    let feedback = BrowserDomainUnblockFeedback(result: result)

    #expect(
      feedback.writtenOutcomes == [
        "example.com": [first: .added],
        "www.example.com": [first: .renewed]
      ])
    #expect(feedback.failureMessage == nil)
    #expect(feedback.skippedDomains.isEmpty)
  }

  @Test func failedDomainsNameEveryFailedHostnameInCandidateOrder() {
    let result = BrowserDomainUnblockResult(
      outcome: .unavailable,
      requestedDomain: "example.com",
      candidateDomains: ["example.com", "www.example.com"],
      serverLabels: [first: "Server A", second: "Server B"],
      mutations: [
        "www.example.com": [first: .failure(.unauthorized)],
        "example.com": [first: .success(.added), second: .failure(.network("offline"))]
      ])

    let feedback = BrowserDomainUnblockFeedback(result: result)

    #expect(feedback.failedDomains == ["example.com", "www.example.com"])
  }

  @Test func skippedDomainsCombineAllowedAndPartnerSkippedInCandidateOrder() {
    let result = BrowserDomainUnblockResult(
      outcome: .notBlocked,
      requestedDomain: "example.com",
      candidateDomains: ["example.com", "www.example.com"],
      serverLabels: [first: "Server A"],
      allowedDomains: ["www.example.com"],
      partnerSkippedDomains: ["example.com"])

    let feedback = BrowserDomainUnblockFeedback(result: result)

    #expect(feedback.skippedDomains == ["example.com", "www.example.com"])
    #expect(feedback.alertDomains == ["www.example.com"])
  }
}

import Foundation

/// Shared browser action used by the menu and keyboard shortcut.
@MainActor
public protocol BrowserDomainUnblocking: AnyObject {
  /// Checks recent query history, writes the hostnames Pi-hole did not allow, and, only when it allowed
  /// some, asks `unblockConfirmation` with the hostnames to show whether to write them too.
  /// Returns one result covering every write.
  func tryUnblock(
    domain: String,
    duration: TimeInterval?,
    unblockConfirmation: @MainActor ([String]) async -> Bool
  ) async -> BrowserDomainUnblockResult
}

/// Aggregate outcome of the managed browser-domain unblock; history failures do not prevent a normal attempt.
public enum BrowserDomainUnblockOutcome: Equatable, Sendable {
  case processed
  case notBlocked
  case unavailable
  case noServers
  case inProgress
  case cancelled
  case failed(ServerError)
}

/// Retains the evidence and managed outcomes for each exact hostname and server.
public struct BrowserDomainUnblockResult: Sendable {
  public let outcome: BrowserDomainUnblockOutcome
  public let requestedDomain: String
  public let candidateDomains: [String]
  /// Hostnames with confirmed ALLOW of their own that were skipped because the site is allowed.
  public let allowedDomains: [String]
  /// Skipped hostnames without ALLOW evidence of their own; a sibling candidate was allowed.
  public let partnerSkippedDomains: [String]
  public let serverLabels: [UUID: String]
  public let mutations: [String: [UUID: Result<DomainUnblockOutcome, ServerError>]]

  public init(
    outcome: BrowserDomainUnblockOutcome,
    requestedDomain: String,
    candidateDomains: [String] = [],
    serverLabels: [UUID: String] = [:],
    mutations: [String: [UUID: Result<DomainUnblockOutcome, ServerError>]] = [:],
    allowedDomains: [String] = [],
    partnerSkippedDomains: [String] = []
  ) {
    self.allowedDomains = allowedDomains
    self.partnerSkippedDomains = partnerSkippedDomains
    self.outcome = outcome
    self.requestedDomain = requestedDomain
    self.candidateDomains = candidateDomains
    self.serverLabels = serverLabels
    self.mutations = mutations
  }
}

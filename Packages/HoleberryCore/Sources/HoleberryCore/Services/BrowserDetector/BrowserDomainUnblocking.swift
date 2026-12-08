import Foundation

/// Shared browser action used by the menu and keyboard shortcut.
@MainActor
public protocol BrowserDomainUnblocking: AnyObject {
  func unblock(domain: String, duration: TimeInterval?) async -> BrowserDomainUnblockResult

  /// Writes the given hostnames without a history check ("Unblock Anyway").
  func unblockAnyway(hostnames: [String], requestedDomain: String, duration: TimeInterval?) async
    -> BrowserDomainUnblockResult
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
  /// Hostnames with confirmed ALLOW and no confirmed DENY; all mutations, including timer changes, were skipped.
  public let allowedDomains: [String]
  /// Hostnames with no queries on a current server and no ALLOW or DENY evidence,
  /// skipped because their partner was allowed.
  public let quietSkippedDomains: [String]
  public let clientIP: String?
  public let serverLabels: [UUID: String]
  public let checks: [String: [UUID: Result<DomainQueryHandling, ServerError>]]
  public let mutations: [String: [UUID: Result<DomainUnblockOutcome, ServerError>]]
  /// The duration chosen for this action; nil means permanent.
  public let duration: TimeInterval?

  public init(
    outcome: BrowserDomainUnblockOutcome,
    requestedDomain: String,
    candidateDomains: [String] = [],
    clientIP: String? = nil,
    serverLabels: [UUID: String] = [:],
    checks: [String: [UUID: Result<DomainQueryHandling, ServerError>]] = [:],
    mutations: [String: [UUID: Result<DomainUnblockOutcome, ServerError>]] = [:],
    allowedDomains: [String] = [],
    quietSkippedDomains: [String] = [],
    duration: TimeInterval? = nil
  ) {
    self.allowedDomains = allowedDomains
    self.quietSkippedDomains = quietSkippedDomains
    self.outcome = outcome
    self.requestedDomain = requestedDomain
    self.candidateDomains = candidateDomains
    self.clientIP = clientIP
    self.serverLabels = serverLabels
    self.checks = checks
    self.mutations = mutations
    self.duration = duration
  }
}

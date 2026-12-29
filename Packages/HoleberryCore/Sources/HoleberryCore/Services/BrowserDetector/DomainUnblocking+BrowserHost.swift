import Foundation

extension DomainUnblocking {
  /// Unblocks a host a browser reported. The client may query both spellings (a typed apex that redirects to
  /// `www.`), so this writes the host and its `www.` sibling, each exactly, and keeps each spelling's results.
  public func unblock(
    browserHost: String, duration: TimeInterval?
  ) async -> BrowserHostUnblockResult {
    let candidates = (try? BrowserDomainUnblockPolicy.candidates(for: browserHost)) ?? [browserHost]
    var results: [String: [UUID: Result<DomainUnblockOutcome, ServerError>]] = [:]
    for candidate in candidates {
      results[candidate] = await unblock(domain: candidate, duration: duration, scope: .all)
    }
    return BrowserHostUnblockResult(
      requestedHost: browserHost, candidates: candidates, results: results)
  }
}

/// Each spelling's per-server results from one browser-host unblock.
public struct BrowserHostUnblockResult: Sendable {
  public let requestedHost: String
  /// Spellings in write order; only `requestedHost` when it is not a valid hostname.
  public let candidates: [String]
  public let results: [String: [UUID: Result<DomainUnblockOutcome, ServerError>]]

  public init(
    requestedHost: String,
    candidates: [String],
    results: [String: [UUID: Result<DomainUnblockOutcome, ServerError>]]
  ) {
    self.requestedHost = requestedHost
    self.candidates = candidates
    self.results = results
  }

  /// Failed spellings in candidate order and the first failure's message, or nil when every spelling succeeded
  /// on at least one server.
  public func failure(failureOrder: [UUID]) -> (domains: [String], message: String)? {
    var domains: [String] = []
    var message: String?
    for candidate in candidates {
      do {
        _ = try (results[candidate] ?? [:]).successfulOutcomes(failureOrder: failureOrder)
      } catch {
        domains.append(candidate)
        if message == nil { message = error.localizedDescription }
      }
    }
    guard let message else { return nil }
    return (domains, message)
  }

  /// Every disabled spelling gets its own warning keyed by that spelling, whatever its sibling's result.
  /// Otherwise one `requestedHost` notice appears only when every spelling was already present and enabled.
  public var alreadyAllowlistedNotices: [String: [UUID: DomainUnblockOutcome]] {
    var notices: [String: [UUID: DomainUnblockOutcome]] = [:]
    for serverID in Set(results.values.flatMap(\.keys)) {
      for notice in Self.alreadyPresentNotices(
        serverID: serverID, requestedHost: requestedHost, candidates: candidates, results: results)
      {
        notices[notice.hostname, default: [:]][serverID] = notice.outcome
      }
    }
    return notices
  }

  private static func alreadyPresentNotices(
    serverID: UUID,
    requestedHost: String,
    candidates: [String],
    results: [String: [UUID: Result<DomainUnblockOutcome, ServerError>]]
  ) -> [(hostname: String, outcome: DomainUnblockOutcome)] {
    let serverResults = results.compactMapValues { $0[serverID] }
    let disabled = candidates.compactMap { candidate -> (hostname: String, outcome: DomainUnblockOutcome)? in
      guard case .success(.alreadyPresent(enabled: false))? = serverResults[candidate] else { return nil }
      return (hostname: candidate, outcome: .alreadyPresent(enabled: false))
    }
    guard
      let ordinary = ordinaryNotice(
        requestedHost: requestedHost, candidates: candidates, results: serverResults)
    else { return disabled }
    return disabled + [ordinary]
  }

  private static func ordinaryNotice(
    requestedHost: String,
    candidates: [String],
    results: [String: Result<DomainUnblockOutcome, ServerError>]
  ) -> (hostname: String, outcome: DomainUnblockOutcome)? {
    var allEnabled = true
    for candidate in candidates {
      guard case .success(.alreadyPresent(let enabled))? = results[candidate] else { return nil }
      guard enabled != false else { return nil }
      if enabled != true { allEnabled = false }
    }
    return (hostname: requestedHost, outcome: .alreadyPresent(enabled: allEnabled ? true : nil))
  }
}

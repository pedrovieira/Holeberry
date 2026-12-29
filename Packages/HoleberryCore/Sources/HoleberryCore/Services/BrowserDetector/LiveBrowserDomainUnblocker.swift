import Foundation

/// Skips browser unblocks when recent client-scoped evidence confirms ALLOW for the site
/// without a conflicting DENY on either spelling.
@MainActor
public final class LiveBrowserDomainUnblocker: BrowserDomainUnblocking {
  private typealias Checks = [String: [UUID: Result<DomainQueryHandling, ServerError>]]
  private typealias Mutations = [String: [UUID: Result<DomainUnblockOutcome, ServerError>]]

  private let servers: any ServerCatalog
  private let history: any DomainQueryHistoryReading
  private let unblocks: any DomainUnblocking
  private let networkInterface: any LocalIPAddressProviding
  private let now: () -> Date
  private var inFlightCandidates: Set<Set<String>> = []

  public init(
    servers: any ServerCatalog,
    history: any DomainQueryHistoryReading,
    unblocks: any DomainUnblocking,
    networkInterface: any LocalIPAddressProviding,
    now: @escaping () -> Date = Date.init
  ) {
    self.servers = servers
    self.history = history
    self.unblocks = unblocks
    self.networkInterface = networkInterface
    self.now = now
  }

  public func tryUnblock(
    domain: String,
    duration: TimeInterval?,
    unblockConfirmation: @MainActor ([String]) async -> Bool
  ) async -> BrowserDomainUnblockResult {
    let candidates: [String]
    do {
      candidates = try BrowserDomainUnblockPolicy.candidates(for: domain)
    } catch {
      return BrowserDomainUnblockResult(outcome: .failed(.invalidDomain(domain)), requestedDomain: domain)
    }
    let key = Set(candidates)
    guard inFlightCandidates.insert(key).inserted else {
      return BrowserDomainUnblockResult(
        outcome: .inProgress, requestedDomain: domain, candidateDomains: candidates)
    }
    defer { inFlightCandidates.remove(key) }

    let end = now()
    let interval = DateInterval(start: end.addingTimeInterval(-900), end: end)
    var request = Request(
      domain: domain,
      candidates: candidates,
      clientIP: networkInterface.localIPAddress(),
      serverLabels: serverLabels(),
      duration: duration)
    guard !request.serverIDs.isEmpty else { return request.result(.noServers) }
    guard !Task.isCancelled else { return request.result(.cancelled) }

    let firstResult = await perform(request, interval: interval, serverURLs: serverURLs())
    let feedback = BrowserDomainUnblockFeedback(result: firstResult)
    guard !feedback.alertDomains.isEmpty else { return firstResult }
    guard await unblockConfirmation(feedback.alertDomains), !Task.isCancelled else {
      return firstResult
    }

    var mutations = firstResult.mutations
    for hostname in feedback.skippedDomains {
      guard !Task.isCancelled else { break }
      addMissingLabels(to: &request)
      mutations[hostname] = await unblocks.unblock(domain: hostname, duration: duration, scope: .all)
    }
    return request.result(outcome(skippedDomains: [], mutations: mutations), mutations: mutations)
  }

  private func perform(
    _ initialRequest: Request, interval: DateInterval, serverURLs: [UUID: String]
  ) async -> BrowserDomainUnblockResult {
    var request = initialRequest
    // A record that expires during the read must still renew or promote the hostname.
    let ownedBeforeRead = Set(
      request.candidates.filter { unblocks.ownsTemporaryUnblock(hostname: $0) })
    var checks: Checks = [:]
    if let clientIP = request.clientIP {
      let histories = await history.getDomainQueryHistory(
        domains: request.candidates, forClientIP: clientIP, interval: interval)
      checks = evaluate(histories, request: request, clientIP: clientIP, interval: interval)
    }
    // Evidence from a server removed or repointed during the read cannot justify a skip.
    let currentServerURLs = Dictionary(uniqueKeysWithValues: servers.servers.map { ($0.id, $0.url) })
    var allowedHosts: Set<String> = []
    var deniedHosts: Set<String> = []
    for domain in request.candidates {
      let currentResults = (checks[domain] ?? [:]).filter { id, _ in
        currentServerURLs[id] == serverURLs[id]
      }
      let handling = currentResults.values.compactMap { try? $0.get() }
      if handling.contains(.permitted) { allowedHosts.insert(domain) }
      if handling.contains(.ruleBlocked) || handling.contains(.upstreamBlocked) {
        deniedHosts.insert(domain)
      }
    }
    // ALLOW for a hostname Holeberry owns may come from its own allowlist entry, so only an
    // unowned ALLOW can justify skipping the site's other spelling. A block always forces writes.
    let unownedAllowed = request.candidates.contains { domain in
      allowedHosts.contains(domain) && !isOwned(domain, ownedBeforeRead: ownedBeforeRead)
    }
    let siteAllowed = unownedAllowed && deniedHosts.isEmpty

    var mutations: Mutations = [:]
    var allowedDomains: [String] = []
    var partnerSkippedDomains: [String] = []
    for domain in request.candidates {
      guard !Task.isCancelled else { break }
      if siteAllowed, !isOwned(domain, ownedBeforeRead: ownedBeforeRead) {
        if allowedHosts.contains(domain) {
          allowedDomains.append(domain)
        } else {
          partnerSkippedDomains.append(domain)
        }
        continue
      }
      // Each write targets the current servers. Keep labels for any that joined since the read.
      addMissingLabels(to: &request)
      mutations[domain] = await unblocks.unblock(domain: domain, duration: request.duration, scope: .all)
    }
    let skippedDomains = request.candidates.filter {
      allowedDomains.contains($0) || partnerSkippedDomains.contains($0)
    }
    return request.result(
      outcome(skippedDomains: skippedDomains, mutations: mutations),
      mutations: mutations,
      allowedDomains: allowedDomains,
      partnerSkippedDomains: partnerSkippedDomains)
  }

  /// An owned record must be renewed or promoted even when ALLOW comes from that same entry.
  private func isOwned(_ domain: String, ownedBeforeRead: Set<String>) -> Bool {
    ownedBeforeRead.contains(domain) || unblocks.ownsTemporaryUnblock(hostname: domain)
  }

  private func evaluate(
    _ histories: [String: [UUID: Result<DomainQueryHistory, ServerError>]],
    request: Request,
    clientIP: String,
    interval: DateInterval
  ) -> Checks {
    var checks: Checks = [:]
    for domain in request.candidates {
      var results: [UUID: Result<DomainQueryHandling, ServerError>] = [:]
      for id in request.serverIDs {
        guard let history = histories[domain]?[id] else {
          results[id] = .failure(.unknown("No query history result was returned."))
          continue
        }
        results[id] = history.map {
          BrowserDomainUnblockPolicy.evaluate($0, domain: domain, clientIP: clientIP, interval: interval)
        }
      }
      checks[domain] = results
    }
    return checks
  }

  private func outcome(skippedDomains: [String], mutations: Mutations) -> BrowserDomainUnblockOutcome {
    let writes = mutations.values.flatMap(\.values)
    let outcomes = writes.compactMap { try? $0.get() }
    if outcomes.contains(where: { [.added, .renewed, .promoted].contains($0) }) {
      return .processed
    }
    // Completed changes stay visible when cancellation stops the remaining candidates.
    if Task.isCancelled { return .cancelled }
    if writes.contains(where: {
      if case .failure = $0 { return true }
      return false
    }) {
      return .unavailable
    }
    // Existing or busy sibling entries must not hide the ALLOW diagnostic.
    if !skippedDomains.isEmpty { return .notBlocked }
    if outcomes.contains(.inProgress) {
      return .inProgress
    }
    if outcomes.contains(where: {
      if case .alreadyPresent = $0 { return true }
      return false
    }) {
      return .processed
    }
    return .unavailable
  }

  private func serverLabels() -> [UUID: String] {
    Dictionary(
      uniqueKeysWithValues: servers.servers.map { server in
        (server.id, servers.displayLabel(for: server.id) ?? server.label ?? server.url)
      })
  }

  private func serverURLs() -> [UUID: String] {
    Dictionary(uniqueKeysWithValues: servers.servers.map { ($0.id, $0.url) })
  }

  private func addMissingLabels(to request: inout Request) {
    for server in servers.servers where request.serverLabels[server.id] == nil {
      request.serverLabels[server.id] = servers.displayLabel(for: server.id) ?? server.label ?? server.url
    }
  }

  private struct Request {
    let domain: String
    let candidates: [String]
    let clientIP: String?
    var serverLabels: [UUID: String]
    let duration: TimeInterval?

    var serverIDs: Set<UUID> { Set(serverLabels.keys) }

    func result(
      _ outcome: BrowserDomainUnblockOutcome,
      mutations: Mutations = [:],
      allowedDomains: [String] = [],
      partnerSkippedDomains: [String] = []
    ) -> BrowserDomainUnblockResult {
      BrowserDomainUnblockResult(
        outcome: outcome,
        requestedDomain: domain,
        candidateDomains: candidates,
        serverLabels: serverLabels,
        mutations: mutations,
        allowedDomains: allowedDomains,
        partnerSkippedDomains: partnerSkippedDomains)
    }
  }
}

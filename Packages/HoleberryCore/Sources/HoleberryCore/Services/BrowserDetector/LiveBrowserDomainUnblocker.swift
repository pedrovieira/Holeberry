import Foundation

/// Skips browser unblocks when recent client-scoped evidence confirms ALLOW without a conflicting DENY.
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

  public func unblock(domain: String, duration: TimeInterval?) async -> BrowserDomainUnblockResult {
    let candidates: [String]
    do {
      candidates = try BrowserDomainUnblockPolicy.candidates(for: domain)
    } catch {
      return BrowserDomainUnblockResult(
        outcome: .failed(.invalidDomain(domain)), requestedDomain: domain, duration: duration)
    }
    let key = Set(candidates)
    guard inFlightCandidates.insert(key).inserted else {
      return BrowserDomainUnblockResult(
        outcome: .inProgress, requestedDomain: domain, candidateDomains: candidates, duration: duration)
    }
    defer { inFlightCandidates.remove(key) }

    let end = now()
    let request = Request(
      domain: domain,
      candidates: candidates,
      clientIP: networkInterface.localIPAddress(),
      serverLabels: serverLabels(),
      serverURLs: serverURLs(),
      interval: DateInterval(start: end.addingTimeInterval(-900), end: end),
      duration: duration)
    guard !request.serverIDs.isEmpty else { return request.result(.noServers) }
    guard !Task.isCancelled else { return request.result(.cancelled) }

    return await perform(request)
  }

  public func unblockAnyway(
    hostnames: [String], requestedDomain: String, duration: TimeInterval?
  ) async -> BrowserDomainUnblockResult {
    let candidates: [String]
    do {
      candidates = try BrowserDomainUnblockPolicy.candidates(for: requestedDomain)
    } catch {
      return BrowserDomainUnblockResult(
        outcome: .failed(.invalidDomain(requestedDomain)), requestedDomain: requestedDomain, duration: duration)
    }
    let key = Set(candidates)
    guard inFlightCandidates.insert(key).inserted else {
      return BrowserDomainUnblockResult(
        outcome: .inProgress, requestedDomain: requestedDomain, candidateDomains: candidates, duration: duration)
    }
    defer { inFlightCandidates.remove(key) }

    let end = now()
    var request = Request(
      domain: requestedDomain,
      candidates: candidates,
      clientIP: nil,
      serverLabels: serverLabels(),
      serverURLs: serverURLs(),
      interval: DateInterval(start: end.addingTimeInterval(-900), end: end),
      duration: duration)
    guard !request.serverIDs.isEmpty else { return request.result(.noServers) }
    guard !Task.isCancelled else { return request.result(.cancelled) }

    var mutations: Mutations = [:]
    for hostname in hostnames {
      guard !Task.isCancelled else { break }
      addMissingLabels(to: &request)
      mutations[hostname] = await unblocks.unblockHostname(hostname, duration: duration)
    }
    return request.result(outcome(skippedDomains: [], mutations: mutations), mutations: mutations)
  }

  private func perform(_ initialRequest: Request) async -> BrowserDomainUnblockResult {
    var request = initialRequest
    // A record that expires during the read must still renew or promote the hostname.
    let ownedBeforeRead = Set(
      request.candidates.filter { unblocks.ownsTemporaryUnblock(hostname: $0) })
    var checks: Checks = [:]
    if let clientIP = request.clientIP {
      let histories = await history.getDomainQueryHistory(
        domains: request.candidates, forClientIP: clientIP, interval: request.interval)
      checks = evaluate(histories, request: request, clientIP: clientIP)
    }
    // Evidence from a server removed or repointed during the read cannot justify a skip.
    let currentServerURLs = Dictionary(uniqueKeysWithValues: servers.servers.map { ($0.id, $0.url) })
    var allowedHosts: Set<String> = []
    var deniedHosts: Set<String> = []
    var quietHosts: Set<String> = []
    for domain in request.candidates {
      let handling = (checks[domain] ?? [:]).compactMap { id, result -> DomainQueryHandling? in
        guard currentServerURLs[id] == request.serverURLs[id] else { return nil }
        return try? result.get()
      }
      let allowed = handling.contains(.permitted)
      let denied = handling.contains(.ruleBlocked) || handling.contains(.upstreamBlocked)
      if allowed { allowedHosts.insert(domain) }
      if denied { deniedHosts.insert(domain) }
      // A silent hostname is only skipped when its partner is allowed; failures stay unclear.
      if !allowed && !denied && handling.contains(.noHistory) { quietHosts.insert(domain) }
    }
    // An owned record must be renewed or promoted even when ALLOW comes from that same entry.
    func owned(_ domain: String) -> Bool {
      ownedBeforeRead.contains(domain) || unblocks.ownsTemporaryUnblock(hostname: domain)
    }
    func allowsSkip(_ domain: String) -> Bool {
      allowedHosts.contains(domain) && !deniedHosts.contains(domain) && !owned(domain)
    }

    var mutations: Mutations = [:]
    var allowedDomains: [String] = []
    var quietSkippedDomains: [String] = []
    for domain in request.candidates {
      guard !Task.isCancelled else { break }
      if allowsSkip(domain) {
        allowedDomains.append(domain)
        continue
      }
      // Pi-hole logs exact names: a silent www partner of an allowed site is not blocked.
      if quietHosts.contains(domain), !owned(domain),
        let partner = request.candidates.first(where: { $0 != domain }),
        allowsSkip(partner)
      {
        quietSkippedDomains.append(domain)
        continue
      }
      // Each write targets the current servers. Keep labels for any that joined since the read.
      addMissingLabels(to: &request)
      mutations[domain] = await unblocks.unblockHostname(domain, duration: request.duration)
    }
    let skippedDomains = request.candidates.filter {
      allowedDomains.contains($0) || quietSkippedDomains.contains($0)
    }
    return request.result(
      outcome(skippedDomains: skippedDomains, mutations: mutations),
      checks: checks,
      mutations: mutations,
      allowedDomains: allowedDomains,
      quietSkippedDomains: quietSkippedDomains)
  }

  private func evaluate(
    _ histories: [String: [UUID: Result<DomainQueryHistory, ServerError>]],
    request: Request,
    clientIP: String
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
          BrowserDomainUnblockPolicy.evaluate($0, domain: domain, clientIP: clientIP, interval: request.interval)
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
    let serverURLs: [UUID: String]
    let interval: DateInterval
    let duration: TimeInterval?

    var serverIDs: Set<UUID> { Set(serverLabels.keys) }

    func result(
      _ outcome: BrowserDomainUnblockOutcome,
      checks: Checks = [:],
      mutations: Mutations = [:],
      allowedDomains: [String] = [],
      quietSkippedDomains: [String] = []
    ) -> BrowserDomainUnblockResult {
      BrowserDomainUnblockResult(
        outcome: outcome,
        requestedDomain: domain,
        candidateDomains: candidates,
        clientIP: clientIP,
        serverLabels: serverLabels,
        checks: checks,
        mutations: mutations,
        allowedDomains: allowedDomains,
        quietSkippedDomains: quietSkippedDomains,
        duration: duration)
    }
  }
}

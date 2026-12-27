import Foundation

/// Combined top blocked domains across the counted servers.
public struct TopBlockedDomains: Equatable, Sendable {
  public enum State: Equatable, Sendable {
    case hidden
    case nothingBlocked
    case list
  }

  public static let fetchLimit = 100
  public static let displayLimit = 10

  public let state: State
  public let totalBlocked: Int
  public let domains: [BlockedDomainCount]
  public let hiddenServerCount: Int

  public init(
    state: State,
    totalBlocked: Int,
    domains: [BlockedDomainCount],
    hiddenServerCount: Int = 0
  ) {
    self.state = state
    self.totalBlocked = totalBlocked
    self.domains = domains
    self.hiddenServerCount = hiddenServerCount
  }

  /// Blocked queries outside `domains`; never negative.
  public var otherBlocked: Int {
    var topBlocked = 0
    for domain in domains {
      let (sum, overflow) = topBlocked.addingReportingOverflow(domain.count)
      if overflow { return 0 }
      topBlocked = sum
    }
    let (remaining, overflow) = totalBlocked.subtractingReportingOverflow(topBlocked)
    if overflow { return 0 }
    return max(0, remaining)
  }

  /// Whole percent of `totalBlocked` in `domains`. 100 only when `otherBlocked` is 0; otherwise 1...99.
  public var topSharePercent: Int {
    guard totalBlocked > 0 else { return 0 }
    let other = otherBlocked
    if other == 0 { return 100 }
    let top = totalBlocked - other
    let percent = Int((Double(top) / Double(totalBlocked) * 100).rounded())
    return min(99, max(1, percent))
  }
}

extension QueryStatisticsBatch {
  /// Summary results, with a failed or missing list turned into that server's failure.
  public var topBlockedResults: [UUID: Result<QuerySummary, ServerError>] {
    var combined: [UUID: Result<QuerySummary, ServerError>] = [:]
    for (id, summary) in results {
      switch summary {
      case .failure:
        combined[id] = summary
      case .success:
        guard let list = topBlockedDomains[id] else {
          combined[id] = .failure(.unknown("Missing top blocked domains result"))
          continue
        }
        switch list {
        case .success:
          combined[id] = summary
        case .failure(let error):
          combined[id] = .failure(error)
        }
      }
    }
    return combined
  }

  /// nil when no server returned both a summary and a list, or on overflow.
  public var combinedTopBlockedDomains: TopBlockedDomains? {
    var totalBlocked = 0
    var hiddenServerCount = 0
    var countedServerCount = 0
    var countsByDomain: [String: Int] = [:]

    for server in servers {
      guard case .success(let summary) = results[server.id] else { continue }
      guard case .success(let entries) = topBlockedDomains[server.id] else { continue }
      if entries.isEmpty && summary.totalBlocked > 0 {
        hiddenServerCount += 1
        continue
      }

      countedServerCount += 1
      var listTotal = 0
      for entry in entries {
        let (sum, overflow) = listTotal.addingReportingOverflow(entry.count)
        if overflow { return nil }
        listTotal = sum
      }
      let serverTotal = max(summary.totalBlocked, listTotal)
      let (newTotal, totalOverflow) = totalBlocked.addingReportingOverflow(serverTotal)
      if totalOverflow { return nil }
      totalBlocked = newTotal

      for entry in entries {
        let (sum, overflow) = countsByDomain[entry.domain, default: 0]
          .addingReportingOverflow(entry.count)
        if overflow { return nil }
        countsByDomain[entry.domain] = sum
      }
    }

    let state: TopBlockedDomains.State
    if countedServerCount > 0 {
      state = totalBlocked > 0 ? .list : .nothingBlocked
    } else if hiddenServerCount > 0 {
      state = .hidden
    } else {
      return nil
    }

    let ranked = BlockedDomainCount.ranked(
      countsByDomain.map { BlockedDomainCount(domain: $0.key, count: $0.value) })
    let domains = Array(ranked.prefix(TopBlockedDomains.displayLimit))
    return TopBlockedDomains(
      state: state,
      totalBlocked: totalBlocked,
      domains: domains,
      hiddenServerCount: hiddenServerCount
    )
  }
}

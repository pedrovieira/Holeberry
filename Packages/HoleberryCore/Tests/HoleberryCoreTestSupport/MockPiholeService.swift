import Foundation
import HoleberryCore

/// Managed operation stubs are explicit; raw operations retain their independent stubs.
@MainActor
public final class MockPiholeService: MockPiholeAPI, PiholeServiceProviding {
  public private(set) var replaceConnectionCallCount = 0
  public private(set) var replaceConnectionLastClient: (any PiholeAPIProviding)?

  public func replaceConnection(with client: any PiholeAPIProviding) {
    replaceConnectionCallCount += 1
    replaceConnectionLastClient = client
  }

  public var unblockDomainStub: Result<DomainUnblockOutcome, any Error> = .success(.added)
  public var unblockDomainHandler: ((String, TimeInterval?) async throws -> DomainUnblockOutcome)?
  public private(set) var unblockDomainCallCount = 0
  public private(set) var unblockDomainLastDomain: String?
  public private(set) var unblockDomainLastDuration: TimeInterval?
  public private(set) var unblockDomainArgs: [(domain: String, duration: TimeInterval?)] = []

  @discardableResult
  public func unblockDomain(_ domain: String, duration: TimeInterval?) async throws -> DomainUnblockOutcome {
    unblockDomainCallCount += 1
    unblockDomainLastDomain = domain
    unblockDomainLastDuration = duration
    unblockDomainArgs.append((domain, duration))
    if let unblockDomainHandler { return try await unblockDomainHandler(domain, duration) }
    return try unblockDomainStub.get()
  }
}

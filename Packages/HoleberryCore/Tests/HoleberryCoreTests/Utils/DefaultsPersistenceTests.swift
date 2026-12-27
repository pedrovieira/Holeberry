import Defaults
import Foundation
import HoleberryCoreTestSupport
import Testing

@testable import HoleberryCore

@Suite("Defaults Persistence")
@MainActor
struct DefaultsPersistenceTests {
  @Test func serversEmptyByDefault() {
    let suite = TestDefaults.makeSuite()
    #expect(Defaults[.servers(suite: suite)].isEmpty)
  }

  @Test func notifyWhenUnblockEndsDefaultsToTrue() {
    let suite = TestDefaults.makeSuite()
    #expect(Defaults[.notifyWhenUnblockEnds(suite: suite)] == true)

    Defaults[.notifyWhenUnblockEnds(suite: suite)] = false
    #expect(Defaults[.notifyWhenUnblockEnds(suite: suite)] == false)
  }

  @Test func notifyWhenDomainUnblockEndsDefaultsToTrue() {
    let suite = TestDefaults.makeSuite()
    #expect(Defaults[.notifyWhenDomainUnblockEnds(suite: suite)] == true)

    Defaults[.notifyWhenDomainUnblockEnds(suite: suite)] = false
    #expect(Defaults[.notifyWhenDomainUnblockEnds(suite: suite)] == false)
  }

  @Test func showPerInstanceStatsDefaultsToTrue() {
    let suite = TestDefaults.makeSuite()
    #expect(Defaults[.showPerInstanceStats(suite: suite)] == true)

    Defaults[.showPerInstanceStats(suite: suite)] = false
    #expect(Defaults[.showPerInstanceStats(suite: suite)] == false)
  }

  @Test func serversSaveAndLoad() {
    let suite = TestDefaults.makeSuite()
    let server = ServerConfig(label: "Test", url: "http://test.com", version: .v6)
    Defaults[.servers(suite: suite)] = [server]
    let loaded = Defaults[.servers(suite: suite)]
    #expect(loaded.count == 1)
    #expect(loaded[0].id == server.id)
    #expect(loaded[0].url == "http://test.com")
  }

  @Test func serversOverwrite() {
    let suite = TestDefaults.makeSuite()
    let server1 = ServerConfig(label: "A", url: "http://a.com", version: .v6)
    let server2 = ServerConfig(label: "B", url: "http://b.com", version: .v6)
    Defaults[.servers(suite: suite)] = [server1]
    Defaults[.servers(suite: suite)] = [server2]
    let loaded = Defaults[.servers(suite: suite)]
    #expect(loaded.count == 1)
    #expect(loaded[0].id == server2.id)
  }

  @Test func serversMultiple() {
    let suite = TestDefaults.makeSuite()
    let server1 = ServerConfig(label: "A", url: "http://a.com", version: .v6)
    let server2 = ServerConfig(label: "B", url: "http://b.com", version: .v6)
    Defaults[.servers(suite: suite)] = [server1, server2]
    let loaded = Defaults[.servers(suite: suite)]
    #expect(loaded.count == 2)
  }

  @Test func serversCorruptedData() {
    let suite = TestDefaults.makeSuite()
    // Can't write corrupted data through Defaults (it encodes properly),
    // so inject bad JSON directly via UserDefaults to test the error path.
    suite.set("<bad json>", forKey: "servers")
    let mockFactory = ConcreteDNSClientFactory(
      authSessionFactory: MockAuthSessionFactory()
    )
    let registry = ServerRegistry()
    let lifecycle = ServerLifecycleCoordinator(
      registry: registry,
      connections: ConcreteConnectionStore(
        serversSuite: suite,
        keychain: MockKeychainManager()
      ),
      reachability: MockNetworkReachabilityMonitor(),
      clientFactory: mockFactory,
      urlSessionFactory: MockURLSessionFactory(),
      versionDetector: PiholeVersionDetector(),
      certificateProbe: MockCertificateProbe(),
      trustScheduler: MockPollScheduler(),
      tempUnblockStore: MockTempUnblockStore(),
      unblockPolicyFactory: ConcreteDomainUnblockPolicyFactory(),
      allowsServerChanges: true
    )
    lifecycle.start()
    #expect(registry.servers.isEmpty)
  }

  @Test func sharedStorageMigrationVersionDefaultsToZero() {
    let suite = TestDefaults.makeSuite()

    #expect(Defaults[.sharedStorageMigrationVersion(suite: suite)] == 0)

    Defaults[.sharedStorageMigrationVersion(suite: suite)] = 1
    #expect(Defaults[.sharedStorageMigrationVersion(suite: suite)] == 1)
  }

  @Test func sharedStorageActivatedVersionDefaultsToZero() {
    let suite = TestDefaults.makeSuite()

    #expect(Defaults[.sharedStorageActivatedVersion(suite: suite)] == 0)

    Defaults[.sharedStorageActivatedVersion(suite: suite)] = 1
    #expect(Defaults[.sharedStorageActivatedVersion(suite: suite)] == 1)
  }

  @Test func migrationVersionsRejectFloatingPointNumbers() {
    let (suiteName, suite) = TestDefaults.makeNamedSuite()
    let keys = [
      Defaults.Keys.sharedStorageMigrationVersion(suite: suite),
      Defaults.Keys.sharedStorageActivatedVersion(suite: suite)
    ]
    let values = [
      NSNumber(value: 0.0), NSNumber(value: 1.0), NSNumber(value: 2.0),
      NSNumber(value: Float(1.0)), NSNumber(value: 1.5)
    ]
    for key in keys {
      for value in values {
        setRawDefaultsValue(value, for: key)

        #expect(throws: DefaultsValueValidationError.malformedValue(key.name)) {
          try PersistedStartupValue.version(key, suiteName: suiteName)
        }
      }
    }
  }

  @Test func migrationVersionsAcceptIntegerNumbers() throws {
    let (suiteName, suite) = TestDefaults.makeNamedSuite()
    let keys = [
      Defaults.Keys.sharedStorageMigrationVersion(suite: suite),
      Defaults.Keys.sharedStorageActivatedVersion(suite: suite)
    ]
    for key in keys {
      for value in [0, 1, 2] {
        setRawDefaultsValue(NSNumber(value: value), for: key)

        #expect(try PersistedStartupValue.version(key, suiteName: suiteName) == value)
      }
    }
  }
}

import Defaults
import Foundation
import HoleberryCoreTestSupport
import Testing

@testable import HoleberryCore

/// Reference error used to prove identity is preserved (not rebuilt) across the store.
private final class ConnectionStoreTestError: Error, CustomStringConvertible {
  let marker: String

  init(_ marker: String) {
    self.marker = marker
  }

  var description: String { "ConnectionStoreTestError(\(marker))" }
}

@MainActor
@Suite("ConnectionStore")
struct ConnectionStoreTests {
  /// Ordinary reads report no connections for a value that cannot be decoded.
  /// Startup owns the decision to preserve it and block editing.
  @Test func unreadableSavedListLoadsAsNoServers() {
    let suite = TestDefaults.makeSuite()
    let key = Defaults.Keys.servers(suite: suite)
    setRawDefaultsValue("not-an-array", for: key)
    let storage = ConcreteConnectionStore(serversSuite: suite, keychain: MockKeychainManager())

    #expect(storage.loadServers().isEmpty)
  }

  /// Startup never hands out this store with editing enabled; it must not
  /// pretend that settings or credentials are available.
  @Test func unavailableStorageReportsNothingAndRefusesCredentials() {
    let storage = UnavailableConnectionStore()
    let id = UUID()

    #expect(storage.loadServers().isEmpty)
    #expect(throws: HoleberryError.storageUnavailable) {
      _ = try storage.readCredential(for: id)
    }
    #expect(throws: HoleberryError.storageUnavailable) {
      try storage.saveCredential("secret", for: id)
    }
    #expect(throws: HoleberryError.storageUnavailable) {
      try storage.deleteCredential(for: id)
    }
    #expect(throws: HoleberryError.storageUnavailable) {
      try storage.removeServer(id: id)
    }
  }

  private func makeConfig(
    id: UUID = UUID(),
    label: String? = nil,
    icon: String? = nil,
    url: String,
    version: PiholeVersion,
    connectionRevision: UUID? = UUID()
  ) -> ServerConfig {
    ServerConfig(
      id: id,
      label: label,
      icon: icon,
      url: url,
      version: version,
      connectionRevision: connectionRevision
    )
  }

  private func expectConfigEquals(_ actual: ServerConfig, _ expected: ServerConfig) {
    #expect(actual.id == expected.id)
    #expect(actual.label == expected.label)
    #expect(actual.icon == expected.icon)
    #expect(actual.url == expected.url)
    #expect(actual.version == expected.version)
    #expect(actual.connectionRevision == expected.connectionRevision)
  }

  // MARK: - Compatibility

  @Test("loads existing arrays with all fields")
  func loadsExistingArraysWithAllFields() {
    let serversSuite = TestDefaults.makeSuite()
    let first = makeConfig(
      label: "Alpha", icon: "star", url: "http://alpha.local/admin", version: .v5)
    let second = makeConfig(
      label: "Beta", icon: "bolt", url: "https://beta.local:8443", version: .v6)
    Defaults[.servers(suite: serversSuite)] = [first, second]

    let storage = ConcreteConnectionStore(serversSuite: serversSuite, keychain: MockKeychainManager())

    let servers = storage.loadServers()
    #expect(servers.count == 2)
    expectConfigEquals(servers[0], first)
    expectConfigEquals(servers[1], second)
  }

  @Test("save uses existing keys and persists empty arrays")
  func saveUsesExistingKeys() {
    let serversSuite = TestDefaults.makeSuite()
    let storage = ConcreteConnectionStore(serversSuite: serversSuite, keychain: MockKeychainManager())
    let first = makeConfig(label: "First", icon: "star", url: "http://first.local", version: .v5)
    let second = makeConfig(label: nil, icon: nil, url: "http://second.local", version: .v6)

    storage.saveServers([first, second])

    let savedConfigs: [ServerConfig] = Defaults[.servers(suite: serversSuite)]
    #expect(savedConfigs.count == 2)
    expectConfigEquals(savedConfigs[0], first)
    expectConfigEquals(savedConfigs[1], second)

    // Replacing with an empty array persists an empty array under the same key.
    storage.saveServers([])
    #expect(Defaults[.servers(suite: serversSuite)].isEmpty)
    #expect(serversSuite.object(forKey: "servers") != nil)
  }

  @Test("loads read the current backing store")
  func loadsReadCurrentBackingStore() {
    let serversSuite = TestDefaults.makeSuite()
    let storage = ConcreteConnectionStore(serversSuite: serversSuite, keychain: MockKeychainManager())
    #expect(storage.loadServers().isEmpty)

    let external = makeConfig(label: "External", icon: "globe", url: "http://external.local", version: .v6)
    Defaults[.servers(suite: serversSuite)] = [external]

    let servers = storage.loadServers()
    #expect(servers.count == 1)
    expectConfigEquals(servers[0], external)
  }

  // MARK: - Separation

  @Test("separates suites and server records")
  func separatesSuitesAndServerRecords() throws {
    let serversSuite = TestDefaults.makeSuite()
    let otherSuite = TestDefaults.makeSuite()
    let firstID = UUID()
    let otherSuiteSentinel = makeConfig(
      label: "Other Suite Sentinel", icon: "x", url: "http://sentinel.local", version: .v5)
    let serversSuiteSentinel = makeConfig(
      label: "Servers Suite Sentinel", icon: "y", url: "http://config-sentinel.local", version: .v6)
    Defaults[.servers(suite: otherSuite)] = [otherSuiteSentinel]
    Defaults[.servers(suite: serversSuite)] = [serversSuiteSentinel]

    let keychain = MockKeychainManager()
    let storage = ConcreteConnectionStore(serversSuite: serversSuite, keychain: keychain)

    let replacement = [
      makeConfig(label: "Replacement", icon: "r", url: "http://replacement.local", version: .v6)
    ]
    storage.saveServers(replacement)

    // The assigned suite alone changes; the other suite keeps its sentinel.
    let savedConfigs: [ServerConfig] = Defaults[.servers(suite: serversSuite)]
    #expect(savedConfigs.count == 1)
    expectConfigEquals(savedConfigs[0], replacement[0])
    let untouchedConfigs: [ServerConfig] = Defaults[.servers(suite: otherSuite)]
    #expect(untouchedConfigs.count == 1)
    expectConfigEquals(untouchedConfigs[0], otherSuiteSentinel)

    // Saving servers leaves credentials alone.
    try keychain.saveCredential("keep-me", for: firstID)
    storage.saveServers([makeConfig(label: "Again", url: "http://again.local", version: .v5)])
    #expect(keychain.storedCredentials[firstID.uuidString] == "keep-me")
  }

  // MARK: - Read isolation

  @Test("server loads read only the servers suite", arguments: [true, false])
  func serverLoadsUseOnlyServersSuite(intendedStorePopulated: Bool) {
    let serversSuite = TestDefaults.makeSuite()
    let otherSuite = TestDefaults.makeSuite()
    let intended = [
      makeConfig(label: "Intended", icon: "star", url: "http://intended.local", version: .v5),
      makeConfig(label: "Second", icon: "bolt", url: "https://second.local:8443", version: .v6)
    ]
    let decoy = [
      makeConfig(label: "Decoy", icon: "x", url: "http://decoy.local", version: .v6)
    ]
    Defaults[.servers(suite: otherSuite)] = decoy
    if intendedStorePopulated {
      Defaults[.servers(suite: serversSuite)] = intended
    }
    let keychain = MockKeychainManager()
    let storage = ConcreteConnectionStore(serversSuite: serversSuite, keychain: keychain)

    let loaded = storage.loadServers()

    #expect(keychain.readCredentialCallCount == 0)
    #expect(keychain.saveCredentialCallCount == 0)
    #expect(keychain.deleteCredentialCallCount == 0)

    if intendedStorePopulated {
      #expect(loaded.count == intended.count)
      for (index, expected) in intended.enumerated() where index < loaded.count {
        expectConfigEquals(loaded[index], expected)
      }
    } else {
      #expect(
        loaded.isEmpty,
        "configurations must never fall back to another suite")
    }
  }

  // MARK: - Credentials

  @Test func clearingTheActivePasswordKeepsTheMigrationCopyUntilConnectionDeletion() throws {
    let serversSuite = TestDefaults.makeNamedSuite()
    let legacy = MockKeychainManager()
    let shared = MockKeychainManager()
    let server = ServerConfig(url: "http://saved.local", version: .v6)
    let storage = ConcreteConnectionStore(
      serversSuite: serversSuite.suite,
      keychain: shared,
      legacyKeychain: legacy
    )
    storage.saveServers([server])
    try legacy.saveCredential("legacy-secret", for: server.id)
    try shared.saveCredential("active-secret", for: server.id)

    try storage.deleteCredential(for: server.id)
    #expect(try legacy.readCredential(for: server.id) == "legacy-secret")
    #expect(try shared.readCredential(for: server.id) == nil)

    try storage.removeServer(id: server.id)
    #expect(try legacy.readCredential(for: server.id) == nil)
    #expect(storage.loadServers().isEmpty)
  }

  @Test func legacyCleanupFailurePreservesActiveCredentialAndConnection() throws {
    let legacy = MockKeychainManager()
    let shared = MockKeychainManager()
    let server = ServerConfig(url: "http://saved.local", version: .v6)
    try legacy.saveCredential("original-secret", for: server.id)
    try shared.saveCredential("active-secret", for: server.id)
    let failure = ConnectionStoreTestError("legacy-locked")
    legacy.deleteErrorStub = failure
    let serversSuite = TestDefaults.makeNamedSuite()
    let storage = ConcreteConnectionStore(
      serversSuite: serversSuite.suite,
      keychain: shared,
      legacyKeychain: legacy
    )
    storage.saveServers([server])

    let error = #expect(throws: ConnectionStoreTestError.self) {
      try storage.removeServer(id: server.id)
    }

    #expect(error === failure)
    #expect(try storage.readCredential(for: server.id) == "active-secret")
    #expect(try legacy.readCredential(for: server.id) == "original-secret")
    #expect(storage.loadServers().map(\.id) == [server.id])

    legacy.deleteErrorStub = nil
    try storage.removeServer(id: server.id)

    #expect(try shared.readCredential(for: server.id) == nil)
    #expect(try legacy.readCredential(for: server.id) == nil)
    #expect(storage.loadServers().isEmpty)
  }

  @Test func activeCredentialDeletionFailurePreservesActiveCredentialAndConnection() throws {
    let legacy = MockKeychainManager()
    let active = MockKeychainManager()
    let server = ServerConfig(url: "http://saved.local", version: .v6)
    let failure = ConnectionStoreTestError("active-locked")
    try legacy.saveCredential("legacy-secret", for: server.id)
    try active.saveCredential("active-secret", for: server.id)
    active.deleteErrorStub = failure
    let serversSuite = TestDefaults.makeNamedSuite()
    let storage = ConcreteConnectionStore(
      serversSuite: serversSuite.suite,
      keychain: active,
      legacyKeychain: legacy
    )
    storage.saveServers([server])

    let error = #expect(throws: ConnectionStoreTestError.self) {
      try storage.removeServer(id: server.id)
    }

    #expect(error === failure)
    #expect(active.deleteCallCount == 1)
    #expect(legacy.deleteCallCount == 1)
    #expect(try active.readCredential(for: server.id) == "active-secret")
    #expect(try legacy.readCredential(for: server.id) == nil)
    #expect(storage.loadServers().map(\.id) == [server.id])

    active.deleteErrorStub = nil
    try storage.removeServer(id: server.id)

    #expect(try active.readCredential(for: server.id) == nil)
    #expect(storage.loadServers().isEmpty)
  }

  @Test("credential reads ignore decoy values in the servers suite")
  func credentialReadsIgnoreDefaultsDecoys() throws {
    let serversSuite = TestDefaults.makeSuite()
    let keychain = MockKeychainManager()
    let storage = ConcreteConnectionStore(serversSuite: serversSuite, keychain: keychain)
    let serverID = UUID()

    // Synthetic test-only keys: production has no credential defaults key.
    serversSuite.set("decoy-servers-suite-credential", forKey: "testOnlyDecoyCredential")
    serversSuite.set(
      "decoy-servers-suite-credential-\(serverID.uuidString)",
      forKey: "testOnlyDecoyCredential-\(serverID.uuidString)")

    #expect(try storage.readCredential(for: serverID) == nil)
    #expect(keychain.readCredentialCallCount == 1)
    #expect(keychain.lastReadServerID == serverID)
    #expect(keychain.storedCredentials[serverID.uuidString] == nil)
  }

  @Test("credential roundtrip goes only to the injected keychain")
  func credentialRoundtrip() throws {
    let serversSuite = TestDefaults.makeNamedSuite()
    let keychain = MockKeychainManager()
    let storage = ConcreteConnectionStore(serversSuite: serversSuite.suite, keychain: keychain)
    let serverID = UUID()
    let secret = "super-secret-token"
    let serversBaseline = NSDictionary(
      dictionary: serversSuite.suite.persistentDomain(forName: serversSuite.name) ?? [:])

    /// The suite may not gain, lose, or change a key during any credential operation.
    /// Reading the exact domain keeps this independent of the merged search list.
    func expectNoSuiteWrites(_ moment: String) {
      let serversNow = NSDictionary(
        dictionary: serversSuite.suite.persistentDomain(forName: serversSuite.name) ?? [:])
      #expect(serversNow.isEqual(serversBaseline), "servers suite changed \(moment)")
    }

    #expect(try storage.readCredential(for: serverID) == nil)
    #expect(keychain.readCredentialCallCount == 1)
    #expect(keychain.lastReadServerID == serverID)
    expectNoSuiteWrites("during an absent read")

    try storage.saveCredential(secret, for: serverID)
    #expect(keychain.saveCredentialCallCount == 1)
    #expect(keychain.lastSavedCredential?.credential == secret)
    #expect(keychain.lastSavedCredential?.serverID == serverID)
    #expect(keychain.storedCredentials[serverID.uuidString] == secret)
    expectNoSuiteWrites("during save")

    #expect(try storage.readCredential(for: serverID) == secret)
    expectNoSuiteWrites("during a successful read")

    try storage.deleteCredential(for: serverID)
    #expect(keychain.deleteCredentialCallCount == 1)
    #expect(keychain.lastDeletedServerID == serverID)
    #expect(try storage.readCredential(for: serverID) == nil)
    expectNoSuiteWrites("during delete")
  }

  @Test("credential errors propagate with identity preserved")
  func credentialErrorsPropagate() {
    let keychain = MockKeychainManager()
    let original = ConnectionStoreTestError("keychain-failure")
    keychain.errorStub = original
    let serversSuite = TestDefaults.makeNamedSuite()
    let storage = ConcreteConnectionStore(serversSuite: serversSuite.suite, keychain: keychain)
    let serverID = UUID()

    let readError = #expect(throws: ConnectionStoreTestError.self) {
      _ = try storage.readCredential(for: serverID)
    }
    #expect(readError === original)

    let saveError = #expect(throws: ConnectionStoreTestError.self) {
      try storage.saveCredential("value", for: serverID)
    }
    #expect(saveError === original)

    let deleteError = #expect(throws: ConnectionStoreTestError.self) {
      try storage.deleteCredential(for: serverID)
    }
    #expect(deleteError === original)
  }

  // MARK: - On-disk format

  /// The stores must read and write the exact keys and element encoding the
  /// previous adapter used, so an upgrade or downgrade is invisible on disk.
  @Test func onDiskFormatUnchanged() throws {
    let serversSuite = TestDefaults.makeFileBackedNamedSuite().suite
    let recordsSuite = TestDefaults.makeFileBackedNamedSuite().suite
    let serverID = try #require(UUID(uuidString: "11111111-2222-3333-4444-555555555555"))
    let revision = try #require(UUID(uuidString: "AAAAAAAA-BBBB-CCCC-DDDD-EEEEEEEEEEEE"))
    let server = makeConfig(
      id: serverID,
      label: "Legacy",
      icon: "star",
      url: "http://legacy.local/admin",
      version: .v5,
      connectionRevision: revision
    )
    let records = [
      TempUnblockRecord(
        domain: "Legacy.Example",
        uuid: "legacy-token",
        startDateUTC: Date(timeIntervalSince1970: 1_700_000_000),
        durationSeconds: 3_600,
        pendingRemoval: true,
        retryCount: 2
      )
    ]

    let serversKey = Defaults.Keys.servers(suite: serversSuite)
    let recordsKey = Defaults.Keys.tempUnblocks(for: serverID, suite: recordsSuite)
    #expect(serversKey.name == "servers")
    #expect(recordsKey.name == "tempUnblocks-\(serverID.uuidString)")

    // `Defaults` stores each Codable element as a sorted-key JSON string, so
    // the raw value is an array of strings. These are the historical bytes
    // pinned as literals: re-encoding the current models here would let a
    // field rename round-trip unnoticed.
    let pinnedServerJSON = Data(
      #"{"connectionRevision":"AAAAAAAA-BBBB-CCCC-DDDD-EEEEEEEEEEEE","icon":"star","id":"11111111-2222-3333-4444-555555555555","label":"Legacy","url":"http:\/\/legacy.local\/admin","version":"v5"}"#
        .utf8)
    let pinnedRecordJSON = Data(
      #"{"domain":"Legacy.Example","durationSeconds":3600,"pendingRemoval":true,"retryCount":2,"startDateUTC":721692800,"uuid":"legacy-token"}"#
        .utf8)
    let seededServers = [String(bytes: pinnedServerJSON, encoding: .utf8)!]
    let seededRecords = [String(bytes: pinnedRecordJSON, encoding: .utf8)!]
    setRawDefaultsValue(seededServers, for: serversKey)
    setRawDefaultsValue(seededRecords, for: recordsKey)

    let connections = ConcreteConnectionStore(
      serversSuite: serversSuite, keychain: MockKeychainManager())
    let tempUnblocks = ConcreteTempUnblockStore(suite: recordsSuite)

    let loadedServers = connections.loadServers()
    #expect(loadedServers.count == 1)
    expectConfigEquals(loadedServers[0], server)

    let loadedRecords = tempUnblocks.loadTemporaryUnblocks(for: serverID)
    #expect(loadedRecords.count == 1)
    expectRecordEquals(loadedRecords[0], records[0])

    connections.saveServers(loadedServers)
    tempUnblocks.saveTemporaryUnblocks(loadedRecords, for: serverID)

    #expect(rawDefaultsValue(for: serversKey) as? [String] == seededServers)
    #expect(rawDefaultsValue(for: recordsKey) as? [String] == seededRecords)
  }

  // MARK: - Removal

  /// The legacy fallback puts both stores on `.standard`. Removing a connection
  /// must leave that server's temporary-unblock records in place.
  @Test func removeServerKeepsTemporaryRecordsOnSharedSuite() throws {
    let suite = TestDefaults.makeSuite()
    let connections = ConcreteConnectionStore(
      serversSuite: suite, keychain: MockKeychainManager())
    let tempUnblocks = ConcreteTempUnblockStore(suite: suite)
    let server = ServerConfig(url: "http://shared.local", version: .v6)
    let records = [
      TempUnblockRecord(
        domain: "shared.example",
        uuid: "shared-token",
        startDateUTC: Date(timeIntervalSince1970: 1_700_010_000),
        durationSeconds: 600,
        pendingRemoval: true,
        retryCount: 1
      )
    ]
    connections.saveServers([server])
    tempUnblocks.saveTemporaryUnblocks(records, for: server.id)

    // Saving the server list leaves the records alone.
    connections.saveServers([server])
    let afterSave = tempUnblocks.loadTemporaryUnblocks(for: server.id)
    #expect(afterSave.count == records.count)
    expectRecordEquals(afterSave[0], records[0])

    try connections.removeServer(id: server.id)

    #expect(connections.loadServers().isEmpty)
    let remaining = tempUnblocks.loadTemporaryUnblocks(for: server.id)
    #expect(remaining.count == records.count)
    expectRecordEquals(remaining[0], records[0])
    #expect(Defaults[.tempUnblocks(for: server.id, suite: suite)].count == records.count)
  }

  private func expectRecordEquals(_ actual: TempUnblockRecord, _ expected: TempUnblockRecord) {
    #expect(actual.domain == expected.domain)
    #expect(actual.uuid == expected.uuid)
    #expect(actual.startDateUTC == expected.startDateUTC)
    #expect(actual.durationSeconds == expected.durationSeconds)
    #expect(actual.pendingRemoval == expected.pendingRemoval)
    #expect(actual.retryCount == expected.retryCount)
  }
}

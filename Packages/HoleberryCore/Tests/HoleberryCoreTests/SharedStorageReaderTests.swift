import Defaults
import Foundation
import HoleberryCoreTestSupport
import Testing

@testable import HoleberryCore

/// The widget reads the completed App Group copy and nothing else.
@Suite("SharedStorageReader")
@MainActor
struct SharedStorageReaderTests {
  // MARK: - Server list without credentials

  @Test func listsSharedServersWithoutResolvingCredentials() throws {
    let fixture = ReaderFixture()
    let server = ServerConfig(label: "Shared", url: "http://shared.local", version: .v6)
    Defaults[.servers(suite: fixture.sharedSuite)] = [server]
    Defaults[.sharedStorageMigrationVersion(suite: fixture.sharedSuite)] = SharedStorageValidation.currentVersion

    let servers = try fixture.reader.servers()

    #expect(servers.map(\.id) == [server.id])
    #expect(fixture.sharedStorage.keychainCallCount == 0)
    #expect(fixture.keychain.readCallCount == 0)
    #expect(fixture.activationRecord == 0)
  }

  @Test func listsNoSharedServersUntilTheCopyIsComplete() {
    let fixture = ReaderFixture()
    Defaults[.servers(suite: fixture.sharedSuite)] = [ServerConfig(url: "http://shared.local", version: .v6)]

    #expect(throws: SharedStorageReaderError.notReady) {
      try fixture.reader.servers()
    }
    #expect(fixture.sharedStorage.keychainCallCount == 0)
    #expect(fixture.activationRecord == 0)
  }

  @Test func listsNoSharedServersWhenTheCopyIsUnreadable() {
    let fixture = ReaderFixture()
    Defaults[.sharedStorageMigrationVersion(suite: fixture.sharedSuite)] = SharedStorageValidation.currentVersion
    setRawDefaultsValue("not-an-array", for: Defaults.Keys.servers(suite: fixture.sharedSuite))

    #expect(throws: SharedStorageReadinessError.malformedServerConfiguration) {
      try fixture.reader.servers()
    }
    #expect(fixture.sharedStorage.keychainCallCount == 0)
  }

  @Test func unknownServerKindFailsTheWholeList() throws {
    let fixture = ReaderFixture()
    let server = ServerConfig(label: "Valid", url: "http://valid.local", version: .v6)
    let encoded = try #require([ServerConfig].bridge.serialize([server]))
    let unknown =
      #"{"id":"22222222-2222-3333-4444-555555555555","url":"http://unknown.local","version":"technitium"}"#
    setRawDefaultsValue(encoded + [unknown], for: Defaults.Keys.servers(suite: fixture.sharedSuite))
    Defaults[.sharedStorageMigrationVersion(suite: fixture.sharedSuite)] = SharedStorageValidation.currentVersion

    #expect(throws: SharedStorageReadinessError.malformedServerConfiguration) {
      try fixture.reader.servers()
    }
  }

  @Test func listsNoSharedServersWhenTheCompletionMarkerIsUnsupported() {
    let fixture = ReaderFixture()
    let version = SharedStorageValidation.currentVersion + 1
    Defaults[.sharedStorageMigrationVersion(suite: fixture.sharedSuite)] = version

    #expect(throws: SharedStorageReadinessError.unsupportedCompletionVersion(version)) {
      try fixture.reader.servers()
    }
    #expect(fixture.sharedStorage.keychainCallCount == 0)
  }

  @Test func listsNoSharedServersWithoutACompletedServerConfiguration() {
    let fixture = ReaderFixture()
    Defaults[.sharedStorageMigrationVersion(suite: fixture.sharedSuite)] = SharedStorageValidation.currentVersion

    #expect(throws: SharedStorageReadinessError.missingServerConfiguration) {
      try fixture.reader.servers()
    }
    #expect(fixture.sharedStorage.keychainCallCount == 0)
  }

  @Test func listsServersFromTheLatestSharedCopy() throws {
    let fixture = ReaderFixture()
    let first = ServerConfig(label: "First", url: "http://first.local", version: .v6)
    Defaults[.servers(suite: fixture.sharedSuite)] = [first]
    Defaults[.sharedStorageMigrationVersion(suite: fixture.sharedSuite)] = SharedStorageValidation.currentVersion

    #expect(try fixture.reader.servers().map(\.id) == [first.id])

    Defaults[.servers(suite: fixture.sharedSuite)] = []
    #expect(try fixture.reader.servers().isEmpty)
    #expect(fixture.sharedStorage.keychainCallCount == 0)
  }

  // MARK: - Connections with shared credentials

  @Test func openingSharedConnectionReaderReadsOnlyTheSharedStoreWithoutActivationOrCredentialAccess() throws {
    let fixture = ReaderFixture()
    let legacy = ServerConfig(url: "http://legacy.local", version: .v5)
    let shared = ServerConfig(label: "Shared", url: "http://shared.local", version: .v6)
    Defaults[.servers(suite: fixture.legacySuite)] = [legacy]
    Defaults[.servers(suite: fixture.sharedSuite)] = [shared]
    Defaults[.sharedStorageMigrationVersion(suite: fixture.sharedSuite)] = SharedStorageValidation.currentVersion

    let connectionReader = try fixture.reader.openConnectionReader()

    #expect(connectionReader.loadServers().map(\.id) == [shared.id])
    #expect(fixture.activationRecord == 0)
    #expect(Defaults[.servers(suite: fixture.legacySuite)].map(\.id) == [legacy.id])
    #expect(fixture.keychain.readCallCount == 0)
    #expect(fixture.keychain.saveCallCount == 0)
    #expect(fixture.keychain.deleteCallCount == 0)
    try fixture.keychain.saveCredential("shared-secret", for: shared.id)
    #expect(try connectionReader.readCredential(for: shared.id) == "shared-secret")
  }

  @Test func openingPendingSharedConnectionReaderDoesNotMigrateOrFallBackToLegacy() throws {
    let fixture = ReaderFixture()
    let server = ServerConfig(url: "http://legacy.local", version: .v6)
    Defaults[.servers(suite: fixture.legacySuite)] = [server]

    #expect(throws: SharedStorageReaderError.notReady) {
      try fixture.reader.openConnectionReader()
    }
    #expect(fixture.sharedMarker == 0)
    #expect(fixture.activationRecord == 0)
    #expect(fixture.sharedStorage.keychainCallCount == 0)
    #expect(Defaults[.servers(suite: fixture.legacySuite)].map(\.id) == [server.id])
  }

  @Test func openingSharedConnectionReaderAcceptsAnExplicitEmptyListAndRevalidatesEachTime() throws {
    let fixture = ReaderFixture()
    Defaults[.servers(suite: fixture.sharedSuite)] = []
    Defaults[.sharedStorageMigrationVersion(suite: fixture.sharedSuite)] = SharedStorageValidation.currentVersion

    let connectionReader = try fixture.reader.openConnectionReader()
    #expect(connectionReader.loadServers().isEmpty)

    Defaults[.sharedStorageMigrationVersion(suite: fixture.sharedSuite)] = 0

    #expect(throws: SharedStorageReaderError.notReady) {
      try fixture.reader.openConnectionReader()
    }
    #expect(fixture.sharedStorage.keychainCallCount == 1)
  }

  @Test func readerIgnoresMalformedLegacyConfigurationAndActivation() throws {
    let fixture = ReaderFixture()
    let server = ServerConfig(url: "http://shared.local", version: .v6)
    Defaults[.servers(suite: fixture.sharedSuite)] = [server]
    Defaults[.sharedStorageMigrationVersion(suite: fixture.sharedSuite)] = SharedStorageValidation.currentVersion
    setRawDefaultsValue("not-an-array", for: Defaults.Keys.servers(suite: fixture.legacySuite))
    let activationKey = Defaults.Keys.sharedStorageActivatedVersion(suite: fixture.legacySuite).name
    fixture.legacySuite.set("invalid", forKey: activationKey)

    let connectionReader = try fixture.reader.openConnectionReader()

    #expect(connectionReader.loadServers().map(\.id) == [server.id])
    #expect(try fixture.reader.servers().map(\.id) == [server.id])
    #expect(fixture.legacySuite.string(forKey: activationKey) == "invalid")
  }

  // MARK: - Read-only connection reader

  @Test func connectionReaderIsNotAWriter() throws {
    let fixture = ReaderFixture()
    Defaults[.servers(suite: fixture.sharedSuite)] = []
    Defaults[.sharedStorageMigrationVersion(suite: fixture.sharedSuite)] = SharedStorageValidation.currentVersion

    let reader = try fixture.reader.openConnectionReader()

    #expect((reader as? any ConnectionStoring) == nil)
    #expect((reader as? any TempUnblockStoring) == nil)
  }

  @Test func connectionReaderReadsSameServersAndCredentials() throws {
    let fixture = ReaderFixture()
    let server = ServerConfig(
      label: "Shared",
      icon: "star",
      url: "http://shared.local",
      version: .v6,
      connectionRevision: UUID()
    )
    Defaults[.servers(suite: fixture.sharedSuite)] = [server]
    Defaults[.sharedStorageMigrationVersion(suite: fixture.sharedSuite)] = SharedStorageValidation.currentVersion
    try fixture.keychain.saveCredential("shared-secret", for: server.id)

    let reader = try fixture.reader.openConnectionReader()
    let store = ConcreteConnectionStore(serversSuite: fixture.sharedSuite, keychain: fixture.keychain)

    let readerServers = reader.loadServers()
    let storeServers = store.loadServers()
    #expect(readerServers.count == 1)
    #expect(storeServers.count == 1)
    let readerServer = try #require(readerServers.first)
    let storeServer = try #require(storeServers.first)
    expectConfigEquals(readerServer, storeServer)
    expectConfigEquals(readerServer, server)
    #expect(try reader.readCredential(for: server.id) == "shared-secret")
  }

  @Test func connectionReaderRequiresReadiness() {
    let pending = ReaderFixture()
    #expect(throws: SharedStorageReaderError.notReady) {
      try pending.reader.openConnectionReader()
    }
    #expect(pending.sharedStorage.keychainCallCount == 0)

    let unsupported = ReaderFixture()
    let version = SharedStorageValidation.currentVersion + 1
    Defaults[.sharedStorageMigrationVersion(suite: unsupported.sharedSuite)] = version
    #expect(throws: SharedStorageReadinessError.unsupportedCompletionVersion(version)) {
      try unsupported.reader.openConnectionReader()
    }
    #expect(unsupported.sharedStorage.keychainCallCount == 0)

    let missing = ReaderFixture()
    Defaults[.sharedStorageMigrationVersion(suite: missing.sharedSuite)] = SharedStorageValidation.currentVersion
    #expect(throws: SharedStorageReadinessError.missingServerConfiguration) {
      try missing.reader.openConnectionReader()
    }
    #expect(missing.sharedStorage.keychainCallCount == 0)

    let malformed = ReaderFixture()
    Defaults[.sharedStorageMigrationVersion(suite: malformed.sharedSuite)] = SharedStorageValidation.currentVersion
    setRawDefaultsValue("not-an-array", for: Defaults.Keys.servers(suite: malformed.sharedSuite))
    #expect(throws: SharedStorageReadinessError.malformedServerConfiguration) {
      try malformed.reader.openConnectionReader()
    }
    #expect(malformed.sharedStorage.keychainCallCount == 0)

    let unavailableLocation = ReaderFixture()
    unavailableLocation.sharedStorage.locationError = ReaderTestError.sharedLocationUnavailable
    #expect(throws: ReaderTestError.sharedLocationUnavailable) {
      try unavailableLocation.reader.openConnectionReader()
    }
    #expect(unavailableLocation.sharedStorage.keychainCallCount == 0)

    let unavailableKeychain = ReaderFixture()
    Defaults[.servers(suite: unavailableKeychain.sharedSuite)] = []
    Defaults[.sharedStorageMigrationVersion(suite: unavailableKeychain.sharedSuite)] =
      SharedStorageValidation.currentVersion
    unavailableKeychain.sharedStorage.keychainError = ReaderTestError.sharedKeychainUnavailable
    #expect(throws: ReaderTestError.sharedKeychainUnavailable) {
      try unavailableKeychain.reader.openConnectionReader()
    }
  }
}

// MARK: - Test Support

/// `ServerConfig` equality compares identities only, so compare every field.
private func expectConfigEquals(_ actual: ServerConfig, _ expected: ServerConfig) {
  #expect(actual.id == expected.id)
  #expect(actual.label == expected.label)
  #expect(actual.icon == expected.icon)
  #expect(actual.url == expected.url)
  #expect(actual.version == expected.version)
  #expect(actual.connectionRevision == expected.connectionRevision)
}

private enum ReaderTestError: Error, Equatable {
  case sharedLocationUnavailable
  case sharedKeychainUnavailable
}

@MainActor
private final class ReaderFixture {
  let sharedSuite: UserDefaults
  let legacySuite: UserDefaults
  let legacySuiteName: String
  let keychain = MockKeychainManager()
  let sharedStorage: StubSharedStorage
  let reader: SharedStorageReader

  init() {
    let shared = TestDefaults.makeNamedSuite()
    let legacy = TestDefaults.makeNamedSuite()
    sharedSuite = shared.suite
    legacySuite = legacy.suite
    legacySuiteName = legacy.name
    let keychain = self.keychain
    sharedStorage = StubSharedStorage(
      location: SharedStorageLocation(suite: shared.suite, suiteName: shared.name),
      keychain: keychain
    )
    reader = SharedStorageReader(sharedStorage: sharedStorage)
  }

  var sharedMarker: Int {
    Defaults[.sharedStorageMigrationVersion(suite: sharedSuite)]
  }

  var activationRecord: Int {
    Defaults[.sharedStorageActivatedVersion(suite: legacySuite)]
  }
}

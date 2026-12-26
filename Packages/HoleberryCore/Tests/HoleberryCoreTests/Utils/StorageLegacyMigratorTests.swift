import Defaults
import Foundation
import HoleberryCoreTestSupport
import Testing

@testable import HoleberryCore

/// Reference error to check cause identity after migration.
private final class MigratorTestError: Error {}

private struct MigratorTestValueError: Error, Equatable {}

/// The two result paths that hand out a writable store.
enum MigratorWriterPath: CaseIterable, Sendable {
  case alreadyActive
  case firstActivation
}

/// Tracks defaults write order.
private final class WriteOrderLog {
  private(set) var events: [String] = []

  func record(_ event: String) {
    events.append(event)
  }

  func lastIndex(of event: String) -> Int? {
    events.lastIndex(of: event)
  }

  func firstIndex(of event: String) -> Int? {
    events.firstIndex(of: event)
  }

  func count(of event: String) -> Int {
    events.filter { $0 == event }.count
  }
}

/// Labels writes by suite.
private final class WriteOrderDefaults: InMemoryUserDefaults {
  private let label: String
  private let log: WriteOrderLog

  init?(suiteName: String, label: String, log: WriteOrderLog) {
    self.label = label
    self.log = log
    super.init(suiteName: suiteName)
  }

  override func set(_ value: Any?, forKey defaultName: String) {
    log.record("\(label).\(defaultName)")
    super.set(value, forKey: defaultName)
  }
}

/// Records activation at credential writes to detect early activation.
private final class CredentialOrderKeychain: KeychainManaging, @unchecked Sendable {
  private let base = MockKeychainManager()
  private let legacySuite: UserDefaults
  private let activationKeyName: String
  private(set) var activationValuesAtWrites: [Int] = []

  init(legacySuite: UserDefaults, activationKeyName: String) {
    self.legacySuite = legacySuite
    self.activationKeyName = activationKeyName
  }

  func saveCredential(_ credential: String, for serverID: UUID) throws {
    activationValuesAtWrites.append(legacySuite.object(forKey: activationKeyName) as? Int ?? 0)
    try base.saveCredential(credential, for: serverID)
  }

  func readCredential(for serverID: UUID) throws -> String? {
    try base.readCredential(for: serverID)
  }

  func deleteCredential(for serverID: UUID) throws {
    try base.deleteCredential(for: serverID)
  }
}

@MainActor
@Suite("StorageLegacyMigrator")
struct StorageLegacyMigratorTests {
  @MainActor
  private final class MigratorFixture {
    let legacy = TestDefaults.makeNamedSuite()
    let shared = TestDefaults.makeNamedSuite()
    let legacyKeychain = MockKeychainManager()
    let sharedKeychain = MockKeychainManager()
    let sharedStorage: StubSharedStorage
    let migrator: StorageLegacyMigrator

    init() {
      sharedStorage = StubSharedStorage(
        location: SharedStorageLocation(suite: shared.suite, suiteName: shared.name),
        keychain: sharedKeychain
      )
      migrator = StorageLegacyMigrator(
        legacySuite: legacy.suite,
        legacySuiteName: legacy.name,
        legacyKeychain: legacyKeychain,
        shared: sharedStorage
      )
    }

    var activationRecord: Int {
      Defaults[.sharedStorageActivatedVersion(suite: legacy.suite)]
    }

    var sharedMarker: Int {
      Defaults[.sharedStorageMigrationVersion(suite: shared.suite)]
    }

    func storeLegacy(_ servers: [ServerConfig], credentials: [UUID: String] = [:]) {
      Defaults[.servers(suite: legacy.suite)] = servers
      for (id, credential) in credentials {
        legacyKeychain.storedCredentials[id.uuidString] = credential
      }
    }

    /// Publishes a completed copy without activation.
    func completeCopyWithoutActivation() throws {
      try StorageLegacyCopyEngine(
        legacySuite: legacy.suite,
        legacySuiteName: legacy.name,
        sharedSuite: shared.suite,
        sharedSuiteName: shared.name,
        legacyKeychain: legacyKeychain,
        sharedKeychain: sharedKeychain
      ).refreshBeforeActivation()
    }

    func publishCompletedCopy(_ servers: [ServerConfig], credentials: [UUID: String] = [:]) {
      Defaults[.servers(suite: shared.suite)] = servers
      Defaults[.sharedStorageMigrationVersion(suite: shared.suite)] = SharedStorageValidation.currentVersion
      for (id, credential) in credentials {
        sharedKeychain.storedCredentials[id.uuidString] = credential
      }
    }

    func markActivated() {
      Defaults[.sharedStorageActivatedVersion(suite: legacy.suite)] = SharedStorageValidation.currentVersion
    }

    func makeServer(_ label: String, version: PiholeVersion = .v6) -> ServerConfig {
      ServerConfig(label: label, url: "http://\(label.lowercased()).local", version: version)
    }

    func failure(_ result: @autoclosure () throws -> StorageLegacyMigrationResult) -> StorageLegacyMigrationFailure? {
      do {
        _ = try result()
        Issue.record("Expected a migration failure")
        return nil
      } catch let failure as StorageLegacyMigrationFailure {
        return failure
      } catch {
        Issue.record("Unexpected error: \(error)")
        return nil
      }
    }
  }

  // MARK: - Already active

  @Test func alreadyActivePreparesTheWriterWithoutReadingLegacy() throws {
    let fixture = MigratorFixture()
    let server = fixture.makeServer("Home")
    fixture.markActivated()
    fixture.publishCompletedCopy([server], credentials: [server.id: "shared-secret"])
    fixture.storeLegacy([fixture.makeServer("Legacy")], credentials: [UUID(): "legacy-secret"])

    let result = try fixture.migrator.runIfNeeded()

    guard case .alreadyActive(let storage) = result else {
      Issue.record("Expected an already-active result")
      return
    }
    #expect(storage.loadServers().map(\.id) == [server.id])
    #expect(try storage.readCredential(for: server.id) == "shared-secret")
    #expect(fixture.legacyKeychain.readCallCount == 0)
    #expect(fixture.legacyKeychain.saveCallCount == 0)
  }

  @Test func alreadyActiveWithPendingCopyRequiresRecovery() {
    let fixture = MigratorFixture()
    fixture.markActivated()

    guard case .recoveryRequired(let cause)? = fixture.failure(try fixture.migrator.runIfNeeded()) else {
      Issue.record("Expected recovery for an activated store with no completion marker")
      return
    }
    #expect(cause as? AppStorageStartupError == .completedStoreMarkerMissing)
    #expect(fixture.legacyKeychain.readCallCount == 0)
  }

  @Test func alreadyActiveWithLocationFailureRequiresRecovery() {
    let fixture = MigratorFixture()
    fixture.markActivated()
    fixture.sharedStorage.locationError = MigratorTestValueError()

    guard case .recoveryRequired(let cause)? = fixture.failure(try fixture.migrator.runIfNeeded()) else {
      Issue.record("Expected recovery when the App Group cannot open")
      return
    }
    #expect(cause as? MigratorTestValueError == MigratorTestValueError())
    #expect(fixture.legacyKeychain.readCallCount == 0)
  }

  @Test func alreadyActiveWithKeychainFailureRequiresRecovery() {
    let fixture = MigratorFixture()
    fixture.markActivated()
    fixture.publishCompletedCopy([fixture.makeServer("Home")])
    fixture.sharedStorage.keychainError = MigratorTestValueError()

    guard case .recoveryRequired(let cause)? = fixture.failure(try fixture.migrator.runIfNeeded()) else {
      Issue.record("Expected recovery when the shared keychain cannot resolve")
      return
    }
    #expect(cause as? MigratorTestValueError == MigratorTestValueError())
    #expect(fixture.legacyKeychain.readCallCount == 0)
  }

  @Test func alreadyActiveWriterRemovesBothCredentialCopies() throws {
    let fixture = MigratorFixture()
    let server = fixture.makeServer("Home")
    fixture.markActivated()
    fixture.publishCompletedCopy([server], credentials: [server.id: "shared-secret"])
    fixture.legacyKeychain.storedCredentials[server.id.uuidString] = "legacy-secret"

    guard case .alreadyActive(let storage) = try fixture.migrator.runIfNeeded() else {
      Issue.record("Expected an already-active result")
      return
    }

    try storage.removeServer(id: server.id)

    #expect(storage.loadServers().isEmpty)
    #expect(fixture.sharedKeychain.storedCredentials[server.id.uuidString] == nil)
    #expect(fixture.legacyKeychain.storedCredentials[server.id.uuidString] == nil)
  }

  @Test("Writer writes only to shared storage", arguments: MigratorWriterPath.allCases)
  func writerWritesOnlyToSharedStorage(path: MigratorWriterPath) throws {
    let fixture = MigratorFixture()
    let existing = fixture.makeServer("Home")
    switch path {
    case .alreadyActive:
      fixture.markActivated()
      fixture.publishCompletedCopy([existing], credentials: [existing.id: "shared-secret"])
    case .firstActivation:
      fixture.storeLegacy([existing], credentials: [existing.id: "legacy-secret"])
    }

    let result = try fixture.migrator.runIfNeeded()
    let storage: any ConnectionStoring
    switch path {
    case .alreadyActive:
      guard case .alreadyActive(let writer) = result else {
        Issue.record("Expected an already-active result")
        return
      }
      storage = writer
    case .firstActivation:
      guard case .activatedNow(let writer) = result else {
        Issue.record("Expected a first activation")
        return
      }
      storage = writer
    }

    let legacyServerIDsBefore = Defaults[.servers(suite: fixture.legacy.suite)].map(\.id)
    let legacySaveCountBefore = fixture.legacyKeychain.saveCallCount
    let newServer = fixture.makeServer("New")

    storage.saveServers([newServer])
    try storage.saveCredential("written-secret", for: newServer.id)

    #expect(Defaults[.servers(suite: fixture.shared.suite)].map(\.id) == [newServer.id])
    #expect(fixture.sharedKeychain.storedCredentials[newServer.id.uuidString] == "written-secret")
    #expect(!Defaults[.servers(suite: fixture.legacy.suite)].contains { $0.id == newServer.id })
    #expect(Defaults[.servers(suite: fixture.legacy.suite)].map(\.id) == legacyServerIDsBefore)
    #expect(fixture.legacyKeychain.storedCredentials[newServer.id.uuidString] == nil)
    #expect(fixture.legacyKeychain.saveCallCount == legacySaveCountBefore)
  }

  // MARK: - Unreadable history

  @Test func unreadableHistoryRepairsOnlyAfterTheKeychainResolves() throws {
    let fixture = MigratorFixture()
    let server = fixture.makeServer("Home")
    let activationKey = Defaults.Keys.sharedStorageActivatedVersion(suite: fixture.legacy.suite).name
    fixture.legacy.suite.set("current", forKey: activationKey)
    fixture.publishCompletedCopy([server], credentials: [server.id: "shared-secret"])
    let legacyServer = fixture.makeServer("Legacy")
    fixture.storeLegacy([legacyServer], credentials: [legacyServer.id: "legacy-secret"])
    fixture.sharedStorage.keychainError = MigratorTestValueError()

    guard case .recoveryRequired(let cause)? = fixture.failure(try fixture.migrator.runIfNeeded()) else {
      Issue.record("Expected recovery while the keychain is unavailable")
      return
    }
    #expect(cause as? MigratorTestValueError == MigratorTestValueError())
    #expect(fixture.legacy.suite.string(forKey: activationKey) == "current")

    fixture.sharedStorage.keychainError = nil
    let result = try fixture.migrator.runIfNeeded()

    guard case .activatedNow(let storage) = result else {
      Issue.record("Expected a repaired activation")
      return
    }
    #expect(storage.loadServers().map(\.id) == [server.id], "repair keeps the existing shared copy")
    #expect(Defaults[.servers(suite: fixture.legacy.suite)].map(\.id) == [legacyServer.id])
    #expect(fixture.activationRecord == SharedStorageValidation.currentVersion)
    #expect(fixture.legacyKeychain.readCallCount == 0, "repair never imports legacy data")
  }

  @Test func unreadableHistoryWithPendingCopyRequiresRecovery() {
    let fixture = MigratorFixture()
    let activationKey = Defaults.Keys.sharedStorageActivatedVersion(suite: fixture.legacy.suite).name
    fixture.legacy.suite.set("current", forKey: activationKey)

    guard case .recoveryRequired(let cause)? = fixture.failure(try fixture.migrator.runIfNeeded()) else {
      Issue.record("Expected recovery for unreadable history with a pending copy")
      return
    }
    #expect(cause as? SharedStorageMigrationError == .malformedActivationRecord)
    #expect(fixture.sharedMarker == 0)
    #expect(fixture.legacy.suite.string(forKey: activationKey) == "current")
  }

  @Test func negativeActivationRecordWithoutCopyRequiresRecovery() {
    let fixture = MigratorFixture()
    let activationKey = Defaults.Keys.sharedStorageActivatedVersion(suite: fixture.legacy.suite).name
    fixture.legacy.suite.set(-1, forKey: activationKey)

    guard case .recoveryRequired(let cause)? = fixture.failure(try fixture.migrator.runIfNeeded()) else {
      Issue.record("Expected recovery for a negative activation record with no valid copy")
      return
    }
    #expect(cause as? SharedStorageMigrationError == .malformedActivationRecord)
    #expect(fixture.activationRecord == -1, "the unreadable record stays as evidence")
    #expect(fixture.sharedMarker == 0)
    #expect(fixture.legacyKeychain.readCallCount == 0)
  }

  @Test func positiveFutureActivationIsPriorCutoverHistory() throws {
    let fixture = MigratorFixture()
    let server = fixture.makeServer("Home")
    fixture.legacy.suite.set(
      SharedStorageValidation.currentVersion + 3,
      forKey: Defaults.Keys.sharedStorageActivatedVersion(suite: fixture.legacy.suite).name
    )
    fixture.publishCompletedCopy([server])

    let result = try fixture.migrator.runIfNeeded()

    guard case .alreadyActive(let storage) = result else {
      Issue.record("Expected a positive activation value to mean prior cutover")
      return
    }
    #expect(storage.loadServers().map(\.id) == [server.id])
    #expect(fixture.legacyKeychain.readCallCount == 0)
  }

  // MARK: - First activation

  @Test func firstActivationImportsAndRecordsActivationLast() throws {
    let fixture = MigratorFixture()
    let server = fixture.makeServer("Home")
    fixture.storeLegacy([server], credentials: [server.id: "legacy-secret"])

    let result = try fixture.migrator.runIfNeeded()

    guard case .activatedNow(let storage) = result else {
      Issue.record("Expected a first activation")
      return
    }
    #expect(storage.loadServers().map(\.id) == [server.id])
    #expect(try storage.readCredential(for: server.id) == "legacy-secret")
    #expect(fixture.sharedMarker == SharedStorageValidation.currentVersion)
    #expect(fixture.activationRecord == SharedStorageValidation.currentVersion)
    #expect(try fixture.legacyKeychain.readCredential(for: server.id) == "legacy-secret")
  }

  @Test func activationIsWrittenOnlyAfterCompletionPublishesAndCredentialsCopy() throws {
    let log = WriteOrderLog()
    let legacyName = TestDefaultsLocation.suiteName(prefix: "com.holeberry.tests.order")
    let sharedName = TestDefaultsLocation.suiteName(prefix: "com.holeberry.tests.order")
    let legacy = try #require(WriteOrderDefaults(suiteName: legacyName, label: "legacy", log: log))
    let shared = try #require(WriteOrderDefaults(suiteName: sharedName, label: "shared", log: log))
    let activationKeyName = Defaults.Keys.sharedStorageActivatedVersion(suite: legacy).name
    let legacyKeychain = MockKeychainManager()
    let sharedKeychain = CredentialOrderKeychain(legacySuite: legacy, activationKeyName: activationKeyName)
    let server = ServerConfig(label: "Home", url: "http://home.local", version: .v6)
    Defaults[.servers(suite: legacy)] = [server]
    try legacyKeychain.saveCredential("legacy-secret", for: server.id)
    let migrator = StorageLegacyMigrator(
      legacySuite: legacy,
      legacySuiteName: legacyName,
      legacyKeychain: legacyKeychain,
      shared: StubSharedStorage(
        location: SharedStorageLocation(suite: shared, suiteName: sharedName),
        keychain: sharedKeychain
      )
    )

    let result = try migrator.runIfNeeded()

    guard case .activatedNow = result else {
      Issue.record("Expected a first activation")
      return
    }
    let publication = "shared.\(Defaults.Keys.sharedStorageMigrationVersion(suite: shared).name)"
    let activation = "legacy.\(activationKeyName)"
    let publicationIndex = try #require(log.lastIndex(of: publication))
    let activationIndex = try #require(log.firstIndex(of: activation))
    #expect(publicationIndex < activationIndex, "completion publishes before the activation write")
    #expect(log.count(of: activation) == 1)
    #expect(sharedKeychain.activationValuesAtWrites == [0], "activation stays zero while credentials copy")
    #expect(Defaults[.sharedStorageActivatedVersion(suite: legacy)] == SharedStorageValidation.currentVersion)
  }

  @Test func completedCopyWithoutActivationRefreshesCurrentLegacyState() throws {
    let fixture = MigratorFixture()
    let original = fixture.makeServer("Old", version: .v5)
    let removed = fixture.makeServer("Removed")
    fixture.storeLegacy(
      [original, removed],
      credentials: [original.id: "old-secret", removed.id: "removed-secret"]
    )
    try fixture.completeCopyWithoutActivation()
    fixture.sharedKeychain.storedCredentials[removed.id.uuidString] = "removed-secret"

    let edited = ServerConfig(id: original.id, label: "Updated", url: "https://updated.local", version: .v6)
    let added = fixture.makeServer("Added")
    fixture.storeLegacy([edited, added], credentials: [original.id: "updated-secret", added.id: "added-secret"])

    let result = try fixture.migrator.runIfNeeded()

    guard case .activatedNow(let storage) = result else {
      Issue.record("Expected the completed copy to refresh and activate")
      return
    }
    let servers = storage.loadServers()
    #expect(servers.map(\.id) == [edited.id, added.id])
    #expect(servers.first?.label == "Updated")
    #expect(try storage.readCredential(for: edited.id) == "updated-secret")
    #expect(try storage.readCredential(for: added.id) == "added-secret")
    #expect(fixture.sharedKeychain.storedCredentials[removed.id.uuidString] == nil)
    #expect(fixture.activationRecord == SharedStorageValidation.currentVersion)
  }

  @Test func firstActivationWithPendingCopyImportsAndActivates() throws {
    let fixture = MigratorFixture()
    let server = fixture.makeServer("Home")
    fixture.storeLegacy([server], credentials: [server.id: "legacy-secret"])

    _ = try fixture.migrator.runIfNeeded()

    #expect(Defaults[.servers(suite: fixture.shared.suite)].map(\.id) == [server.id])
    #expect(try fixture.sharedKeychain.readCredential(for: server.id) == "legacy-secret")
  }

  @Test func keychainResolutionFailurePermitsFallbackWithoutWrites() {
    let fixture = MigratorFixture()
    let server = fixture.makeServer("Home")
    fixture.storeLegacy([server], credentials: [server.id: "legacy-secret"])
    fixture.publishCompletedCopy([server])
    fixture.sharedStorage.keychainError = MigratorTestValueError()

    guard case .beforeActivation(let cause)? = fixture.failure(try fixture.migrator.runIfNeeded()) else {
      Issue.record("Expected fallback eligibility when the shared keychain cannot resolve")
      return
    }
    #expect(cause as? MigratorTestValueError == MigratorTestValueError())
    #expect(fixture.sharedMarker == SharedStorageValidation.currentVersion)
    #expect(fixture.activationRecord == 0)
    #expect(fixture.sharedKeychain.storedCredentials.isEmpty)
  }

  @Test func locationFailurePermitsFallbackWithoutWrites() {
    let fixture = MigratorFixture()
    let server = fixture.makeServer("Home")
    fixture.storeLegacy([server], credentials: [server.id: "legacy-secret"])
    fixture.sharedStorage.locationError = MigratorTestValueError()

    guard case .beforeActivation(let cause)? = fixture.failure(try fixture.migrator.runIfNeeded()) else {
      Issue.record("Expected fallback eligibility when the App Group cannot open")
      return
    }
    #expect(cause as? MigratorTestValueError == MigratorTestValueError())
    #expect(fixture.sharedMarker == 0)
    #expect(fixture.activationRecord == 0)
  }

  @Test func malformedSharedEvidenceRequiresRecoveryWithoutRewritingIt() {
    let fixture = MigratorFixture()
    fixture.storeLegacy([fixture.makeServer("Legacy")])
    let key = Defaults.Keys.servers(suite: fixture.shared.suite)
    let malformed: [String] = ["not-json"]
    setRawDefaultsValue(malformed, for: key)
    Defaults[.sharedStorageMigrationVersion(suite: fixture.shared.suite)] = SharedStorageValidation.currentVersion

    guard case .recoveryRequired(let cause)? = fixture.failure(try fixture.migrator.runIfNeeded()) else {
      Issue.record("Expected recovery for malformed shared evidence")
      return
    }
    #expect(cause as? SharedStorageReadinessError == .malformedServerConfiguration)
    #expect(rawDefaultsValue(for: key) as? [String] == malformed)
    #expect(fixture.activationRecord == 0)
  }

  @Test func unknownServerKindRequiresRecoveryWithoutRewritingTheList() throws {
    let fixture = MigratorFixture()
    fixture.markActivated()
    let server = fixture.makeServer("Home")
    let encoded = try #require([ServerConfig].bridge.serialize([server]))
    let unknown =
      #"{"id":"22222222-2222-3333-4444-555555555555","url":"http://unknown.local","version":"technitium"}"#
    let saved = encoded + [unknown]
    let key = Defaults.Keys.servers(suite: fixture.shared.suite)
    setRawDefaultsValue(saved, for: key)
    Defaults[.sharedStorageMigrationVersion(suite: fixture.shared.suite)] = SharedStorageValidation.currentVersion

    guard case .recoveryRequired(let cause)? = fixture.failure(try fixture.migrator.runIfNeeded()) else {
      Issue.record("Expected recovery for an unknown server kind")
      return
    }
    #expect(cause as? SharedStorageReadinessError == .malformedServerConfiguration)
    #expect(rawDefaultsValue(for: key) as? [String] == saved)
  }

  @Test func unsupportedSharedMarkerRequiresRecovery() {
    let fixture = MigratorFixture()
    fixture.storeLegacy([fixture.makeServer("Legacy")])
    let unsupported = SharedStorageValidation.currentVersion + 1
    Defaults[.sharedStorageMigrationVersion(suite: fixture.shared.suite)] = unsupported

    guard case .recoveryRequired(let cause)? = fixture.failure(try fixture.migrator.runIfNeeded()) else {
      Issue.record("Expected recovery for an unsupported shared marker")
      return
    }
    #expect(cause as? SharedStorageReadinessError == .unsupportedCompletionVersion(unsupported))
    #expect(fixture.activationRecord == 0)
    #expect(fixture.sharedStorage.keychainCallCount == 0)
  }

  @Test func malformedPriorSharedListPermitsFallbackWhileCompletionIsZero() throws {
    let fixture = MigratorFixture()
    let server = fixture.makeServer("Home")
    fixture.storeLegacy([server], credentials: [server.id: "legacy-secret"])
    let key = Defaults.Keys.servers(suite: fixture.shared.suite)
    let malformed: [String] = ["not-json"]
    setRawDefaultsValue(malformed, for: key)

    guard case .beforeActivation(let cause)? = fixture.failure(try fixture.migrator.runIfNeeded()) else {
      Issue.record("Expected fallback eligibility for an unpublished malformed prior list")
      return
    }
    #expect(cause as? SharedStorageReadinessError == .malformedServerConfiguration)
    #expect(rawDefaultsValue(for: key) as? [String] == malformed)
    #expect(fixture.sharedMarker == 0)
    #expect(fixture.activationRecord == 0)
    #expect(try fixture.legacyKeychain.readCredential(for: server.id) == "legacy-secret")
  }

  @Test func malformedLegacyOnlyPermitsStartupFallbackValidation() {
    let fixture = MigratorFixture()
    setRawDefaultsValue("not-an-array", for: Defaults.Keys.servers(suite: fixture.legacy.suite))

    guard case .beforeActivation(let cause)? = fixture.failure(try fixture.migrator.runIfNeeded()) else {
      Issue.record("Expected fallback eligibility for a malformed legacy list")
      return
    }
    #expect(cause as? SharedStorageMigrationError == .malformedLegacyConfiguration)
    #expect(fixture.sharedMarker == 0)
    #expect(fixture.activationRecord == 0)
    #expect(fixture.sharedKeychain.storedCredentials.isEmpty)
  }

  @Test func credentialCopyFailureStaysRetryable() throws {
    let fixture = MigratorFixture()
    let server = fixture.makeServer("Home")
    fixture.storeLegacy([server], credentials: [server.id: "legacy-secret"])
    fixture.sharedKeychain.saveErrorStub = MigratorTestValueError()

    guard case .beforeActivation(let cause)? = fixture.failure(try fixture.migrator.runIfNeeded()) else {
      Issue.record("Expected fallback eligibility when the credential copy fails")
      return
    }
    #expect(cause as? MigratorTestValueError == MigratorTestValueError())
    #expect(fixture.sharedMarker == 0)
    #expect(fixture.activationRecord == 0)
    #expect(try fixture.legacyKeychain.readCredential(for: server.id) == "legacy-secret")

    fixture.sharedKeychain.saveErrorStub = nil
    let result = try fixture.migrator.runIfNeeded()

    guard case .activatedNow(let storage) = result else {
      Issue.record("Expected the retry to activate")
      return
    }
    #expect(try storage.readCredential(for: server.id) == "legacy-secret")
    #expect(fixture.activationRecord == SharedStorageValidation.currentVersion)
  }

  @Test func repeatCallsReturnAlreadyActiveWithoutImportingLegacy() throws {
    let fixture = MigratorFixture()
    let server = fixture.makeServer("Home")
    fixture.storeLegacy([server], credentials: [server.id: "legacy-secret"])
    _ = try fixture.migrator.runIfNeeded()
    let legacyReadsAfterActivation = fixture.legacyKeychain.readCallCount

    let late = fixture.makeServer("Late")
    fixture.legacyKeychain.storedCredentials[late.id.uuidString] = "late-secret"
    Defaults[.servers(suite: fixture.legacy.suite)] = [server, late]

    let repeatResult = try fixture.migrator.runIfNeeded()

    guard case .alreadyActive(let storage) = repeatResult else {
      Issue.record("Expected the second call to report an already-active store")
      return
    }
    #expect(storage.loadServers().map(\.id) == [server.id])
    #expect(fixture.legacyKeychain.readCallCount == legacyReadsAfterActivation)
    #expect(fixture.activationRecord == SharedStorageValidation.currentVersion)
  }

  @Test func restoredWriterClearingAPasswordKeepsTheLegacyCopy() throws {
    let fixture = MigratorFixture()
    let server = fixture.makeServer("Home")
    fixture.storeLegacy([server], credentials: [server.id: "legacy-secret"])
    fixture.legacyKeychain.storedCredentials[server.id.uuidString] = "legacy-secret"

    let result = try fixture.migrator.runIfNeeded()
    guard case .activatedNow(let storage) = result else {
      Issue.record("Expected a first activation")
      return
    }

    try storage.deleteCredential(for: server.id)

    #expect(fixture.sharedKeychain.storedCredentials[server.id.uuidString] == nil)
    #expect(fixture.legacyKeychain.storedCredentials[server.id.uuidString] == "legacy-secret")
  }
}

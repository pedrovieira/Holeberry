import Defaults
import Foundation
import HoleberryCoreTestSupport
import Testing

@testable import HoleberryCore

@Suite("AppStorageStartup")
@MainActor
struct AppStorageStartupTests {
  // MARK: - First launches

  @Test func freshInstallStartsOnSharedStorage() throws {
    let fixture = StartupFixture()

    let outcome = fixture.start()

    guard case .shared(let storage, let activatedNow) = outcome else {
      Issue.record("Expected shared storage on a fresh install")
      return
    }
    #expect(activatedNow)
    #expect(storage.loadServers().isEmpty)
    #expect(outcome.status == .shared)
    #expect(fixture.sharedMarker == SharedStorageValidation.currentVersion)
    #expect(fixture.activationRecord == SharedStorageValidation.currentVersion)
  }

  @Test func passwordlessServerUpgradeSucceeds() throws {
    let fixture = StartupFixture()
    let passwordless = ServerConfig(id: UUID(), label: "Open", url: "http://open.local", version: .v6)
    Defaults[.servers(suite: fixture.legacySuite)] = [passwordless]

    let outcome = fixture.start()

    guard case .shared(let storage, let activatedNow) = outcome else {
      Issue.record("Expected shared storage after copying a passwordless server")
      return
    }
    #expect(activatedNow)
    #expect(storage.loadServers().map(\.id) == [passwordless.id])
    #expect(try storage.readCredential(for: passwordless.id) == nil)
    #expect(try fixture.sharedKeychain.readCredential(for: passwordless.id) == nil)
    #expect(fixture.sharedMarker == SharedStorageValidation.currentVersion)
  }

  @Test func upgradeCopiesCredentialBearingServerAndKeepsLegacyOriginals() throws {
    let fixture = StartupFixture()
    let server = ServerConfig(id: UUID(), label: "Home", url: "http://home.local", version: .v6)
    Defaults[.servers(suite: fixture.legacySuite)] = [server]
    try fixture.legacyKeychain.saveCredential("legacy-secret", for: server.id)

    let outcome = fixture.start()

    guard case .shared(let storage, let activatedNow) = outcome else {
      Issue.record("Expected shared storage after the first copy")
      return
    }
    #expect(activatedNow)
    #expect(storage.loadServers().map(\.id) == [server.id])
    #expect(try storage.readCredential(for: server.id) == "legacy-secret")
    #expect(try fixture.legacyKeychain.readCredential(for: server.id) == "legacy-secret")
    #expect(Defaults[.servers(suite: fixture.legacySuite)].map(\.id) == [server.id])
    #expect(fixture.activationRecord == SharedStorageValidation.currentVersion)
  }

  // MARK: - Retry after an interrupted copy

  @Test func legacyEditsDuringFallbackRefreshCompletedCopyBeforeActivation() throws {
    let fixture = StartupFixture()
    let original = ServerConfig(id: UUID(), label: "Old", url: "http://old.local", version: .v5)
    let removed = ServerConfig(id: UUID(), url: "http://removed.local", version: .v6)
    Defaults[.servers(suite: fixture.legacySuite)] = [original, removed]
    try fixture.legacyKeychain.saveCredential("old-secret", for: original.id)
    try fixture.legacyKeychain.saveCredential("removed-secret", for: removed.id)
    try fixture.completeCopyWithoutActivation()
    fixture.sharedStorage.locationError = StartupTestError.sharedLocationUnavailable

    let fallback = try #require(fixture.start().storage)
    try fallback.removeServer(id: removed.id)
    let edited = ServerConfig(id: original.id, label: "Updated", url: "https://updated.local", version: .v6)
    let added = ServerConfig(id: UUID(), url: "http://added.local", version: .v6)
    fallback.saveServers([edited, added])
    try fallback.saveCredential("updated-secret", for: edited.id)
    try fallback.saveCredential("added-secret", for: added.id)
    fixture.sharedStorage.locationError = nil

    let outcome = fixture.start()

    guard case .shared(let storage, let activatedNow) = outcome else {
      Issue.record("Expected the completed copy to refresh before activation")
      return
    }
    #expect(activatedNow)
    let servers = storage.loadServers()
    try #require(servers.count == 2)
    #expect(servers.map(\.id) == [edited.id, added.id])
    #expect(servers[0].label == "Updated")
    #expect(servers[0].url == "https://updated.local")
    #expect(servers[0].version == .v6)
    #expect(try storage.readCredential(for: edited.id) == "updated-secret")
    #expect(try storage.readCredential(for: added.id) == "added-secret")
    #expect(try fixture.sharedKeychain.readCredential(for: removed.id) == nil)
    #expect(fixture.activationRecord == SharedStorageValidation.currentVersion)
  }

  @Test func legacyCredentialRemovalDuringFallbackClearsCompletedSharedCopy() throws {
    let fixture = StartupFixture()
    let server = ServerConfig(id: UUID(), url: "http://saved.local", version: .v6)
    Defaults[.servers(suite: fixture.legacySuite)] = [server]
    try fixture.legacyKeychain.saveCredential("old-secret", for: server.id)
    try fixture.completeCopyWithoutActivation()
    fixture.sharedStorage.locationError = StartupTestError.sharedLocationUnavailable

    let fallback = try #require(fixture.start().storage)
    try fallback.deleteCredential(for: server.id)
    fixture.sharedStorage.locationError = nil

    let outcome = fixture.start()

    #expect(outcome.status == .shared)
    let storage = try #require(outcome.storage)
    #expect(storage.loadServers().map(\.id) == [server.id])
    #expect(try storage.readCredential(for: server.id) == nil)
  }

  @Test func failedRefreshLeavesCompletedCopyPendingAndRetriesLatestLegacyState() throws {
    let fixture = StartupFixture()
    let server = ServerConfig(id: UUID(), url: "http://saved.local", version: .v6)
    Defaults[.servers(suite: fixture.legacySuite)] = [server]
    try fixture.legacyKeychain.saveCredential("old-secret", for: server.id)
    try fixture.completeCopyWithoutActivation()
    try fixture.legacyKeychain.saveCredential("updated-secret", for: server.id)
    fixture.sharedKeychain.saveErrorStub = StartupTestError.credentialCopyFailed

    let outcome = fixture.start()

    guard case .legacy(let storage, let cause) = outcome else {
      Issue.record("Expected validated legacy fallback after the refresh failed")
      return
    }
    #expect(cause as? StartupTestError == .credentialCopyFailed)
    #expect(fixture.sharedMarker == 0)
    #expect(fixture.activationRecord == 0)
    #expect(
      try SharedStorageValidation.readiness(in: fixture.sharedSuite, suiteName: fixture.sharedSuiteName) == .pending)
    #expect(try storage.readCredential(for: server.id) == "updated-secret")

    try storage.saveCredential("latest-secret", for: server.id)
    fixture.sharedKeychain.saveErrorStub = nil
    let retry = fixture.start()

    #expect(retry.status == .shared)
    let refreshed = try #require(retry.storage)
    #expect(try refreshed.readCredential(for: server.id) == "latest-secret")
    #expect(fixture.activationRecord == SharedStorageValidation.currentVersion)
    #expect(fixture.sharedMarker == SharedStorageValidation.currentVersion)
  }

  @Test func unreadableLegacyDoesNotActivateOrInvalidateCompletedSharedCopy() throws {
    let fixture = StartupFixture()
    let server = ServerConfig(id: UUID(), url: "http://saved.local", version: .v6)
    Defaults[.servers(suite: fixture.legacySuite)] = [server]
    try fixture.legacyKeychain.saveCredential("saved-secret", for: server.id)
    try fixture.completeCopyWithoutActivation()
    setRawDefaultsValue("not-an-array", for: Defaults.Keys.servers(suite: fixture.legacySuite))

    let outcome = fixture.start()

    guard case .setupFailure(let error) = outcome else {
      Issue.record("Expected invalid legacy data to block activation of an older shared copy")
      return
    }
    #expect(error as? SharedStorageMigrationError == .malformedLegacyConfiguration)
    #expect(fixture.activationRecord == 0)
    #expect(fixture.sharedMarker == SharedStorageValidation.currentVersion)
    #expect(Defaults[.servers(suite: fixture.sharedSuite)].map(\.id) == [server.id])
    #expect(try fixture.sharedKeychain.readCredential(for: server.id) == "saved-secret")
  }

  @Test(arguments: [false, true])
  func unsupportedSharedVersionDoesNotRefreshLegacy(newer: Bool) {
    let version = newer ? SharedStorageValidation.currentVersion + 1 : -1
    let fixture = StartupFixture()
    let legacy = ServerConfig(id: UUID(), url: "http://legacy.local", version: .v5)
    let shared = ServerConfig(id: UUID(), url: "http://shared.local", version: .v6)
    Defaults[.servers(suite: fixture.legacySuite)] = [legacy]
    Defaults[.servers(suite: fixture.sharedSuite)] = [shared]
    Defaults[.sharedStorageMigrationVersion(suite: fixture.sharedSuite)] = version

    let outcome = fixture.start()

    guard case .setupFailure(let error) = outcome else {
      Issue.record("Expected unsupported shared storage to block migration")
      return
    }
    #expect(error as? SharedStorageReadinessError == .unsupportedCompletionVersion(version))
    #expect(Defaults[.servers(suite: fixture.sharedSuite)].map(\.id) == [shared.id])
    #expect(fixture.sharedMarker == version)
    #expect(fixture.activationRecord == 0)
    #expect(fixture.legacyKeychain.readCallCount == 0)
    #expect(fixture.sharedStorage.keychainCallCount == 0)
  }

  @Test func interruptedCopyKeepsLegacyStorageAndRetriesSafely() throws {
    let fixture = StartupFixture()
    let server = ServerConfig(id: UUID(), label: "Home", url: "http://home.local", version: .v6)
    Defaults[.servers(suite: fixture.legacySuite)] = [server]
    try fixture.legacyKeychain.saveCredential("legacy-secret", for: server.id)
    fixture.sharedKeychain.saveErrorStub = StartupTestError.credentialCopyFailed

    let first = fixture.start()

    guard case .legacy(let legacyStorage, let cause) = first else {
      Issue.record("Expected legacy storage while the first copy is pending")
      return
    }
    #expect(cause as? StartupTestError == .credentialCopyFailed)
    #expect(first.status == .legacy)
    #expect(first.activatedNow == false)
    #expect(legacyStorage.loadServers().map(\.id) == [server.id])
    #expect(try legacyStorage.readCredential(for: server.id) == "legacy-secret")
    #expect(fixture.sharedMarker == 0)
    #expect(fixture.activationRecord == 0)
    #expect(try fixture.legacyKeychain.readCredential(for: server.id) == "legacy-secret")

    fixture.sharedKeychain.saveErrorStub = nil

    let retry = fixture.start()

    guard case .shared(let sharedStorage, let activatedNow) = retry else {
      Issue.record("Expected shared storage after a successful retry")
      return
    }
    #expect(activatedNow)
    #expect(sharedStorage.loadServers().map(\.id) == [server.id])
    #expect(try sharedStorage.readCredential(for: server.id) == "legacy-secret")
    #expect(fixture.sharedMarker == SharedStorageValidation.currentVersion)
    #expect(fixture.activationRecord == SharedStorageValidation.currentVersion)
  }

  // MARK: - Cutover authority

  @Test func completedCopyNeverReimportsLaterLegacyEdits() throws {
    let fixture = StartupFixture()
    let original = ServerConfig(id: UUID(), label: "Home", url: "http://home.local", version: .v6)
    Defaults[.servers(suite: fixture.legacySuite)] = [original]
    try fixture.legacyKeychain.saveCredential("original-secret", for: original.id)
    guard case .shared = fixture.start() else {
      Issue.record("Expected the first launch to complete the copy")
      return
    }

    let late = ServerConfig(id: UUID(), label: "Late", url: "http://late.local", version: .v5)
    Defaults[.servers(suite: fixture.legacySuite)] = [original, late]
    try fixture.legacyKeychain.saveCredential("late-secret", for: late.id)
    let legacyReadsBefore = fixture.legacyKeychain.readCallCount

    let second = fixture.start()

    guard case .shared(let storage, let activatedNow) = second else {
      Issue.record("Expected shared storage to stay authoritative")
      return
    }
    #expect(activatedNow == false)
    #expect(storage.loadServers().map(\.id) == [original.id])
    #expect(try storage.readCredential(for: late.id) == nil)
    #expect(fixture.legacyKeychain.readCallCount == legacyReadsBefore)
    #expect(fixture.sharedMarker == SharedStorageValidation.currentVersion)
  }

  @Test func activatedStoreWithResetSharedDataReportsSetupFailureWithoutReplay() {
    let fixture = StartupFixture()
    let server = ServerConfig(id: UUID(), url: "http://legacy.local", version: .v6)
    Defaults[.servers(suite: fixture.legacySuite)] = [server]
    Defaults[.sharedStorageActivatedVersion(suite: fixture.legacySuite)] = SharedStorageValidation.currentVersion

    let outcome = fixture.start()

    guard case .setupFailure(let error) = outcome else {
      Issue.record("Expected a setup failure instead of replaying legacy data")
      return
    }
    #expect(error as? AppStorageStartupError == .completedStoreMarkerMissing)
    #expect(outcome.status == .recovery)
    #expect(outcome.storage == nil)
    #expect(fixture.sharedMarker == 0)
    #expect(fixture.legacyKeychain.readCallCount == 0)
  }

  @Test func activatedStoreWithUnsupportedSharedVersionReportsSetupFailureWithoutReplay() {
    let fixture = StartupFixture()
    let server = ServerConfig(id: UUID(), url: "http://legacy.local", version: .v6)
    Defaults[.servers(suite: fixture.legacySuite)] = [server]
    Defaults[.sharedStorageActivatedVersion(suite: fixture.legacySuite)] = SharedStorageValidation.currentVersion
    let unsupported = SharedStorageValidation.currentVersion + 1
    fixture.sharedSuite.set(
      unsupported,
      forKey: Defaults.Keys.sharedStorageMigrationVersion(suite: fixture.sharedSuite).name
    )

    let outcome = fixture.start()

    guard case .setupFailure(let error) = outcome else {
      Issue.record("Expected a setup failure for an unsupported completed copy")
      return
    }
    #expect(error as? SharedStorageReadinessError == .unsupportedCompletionVersion(unsupported))
    #expect(outcome.status == .recovery)
    #expect(outcome.storage == nil)
    #expect(fixture.sharedMarker == unsupported, "the unsupported evidence stays untouched")
    #expect(fixture.legacyKeychain.readCallCount == 0)
  }

  @Test func activatedStoreWithUnreadableSharedServersReportsSetupFailure() {
    let fixture = StartupFixture()
    Defaults[.sharedStorageActivatedVersion(suite: fixture.legacySuite)] = SharedStorageValidation.currentVersion
    fixture.sharedSuite.set(
      SharedStorageValidation.currentVersion,
      forKey: Defaults.Keys.sharedStorageMigrationVersion(suite: fixture.sharedSuite).name
    )
    fixture.sharedSuite.set(
      "not-an-array",
      forKey: Defaults.Keys.servers(suite: fixture.sharedSuite).name
    )

    let outcome = fixture.start()

    guard case .setupFailure(let error) = outcome else {
      Issue.record("Expected a setup failure for unreadable shared servers")
      return
    }
    #expect(error as? SharedStorageReadinessError == .malformedServerConfiguration)
    #expect(outcome.storage == nil)
    #expect(fixture.legacyKeychain.readCallCount == 0)
  }

  // MARK: - Unreadable or incompatible data

  @Test func unreadableLegacyConfigurationReportsSetupFailure() throws {
    let fixture = StartupFixture()
    let key = Defaults.Keys.servers(suite: fixture.legacySuite)
    let malformed: [String] = ["not-json"]
    setRawDefaultsValue(malformed, for: key)

    let outcome = fixture.start()

    guard case .setupFailure(let error) = outcome else {
      Issue.record("Expected a setup failure for an unreadable legacy list")
      return
    }
    #expect(error as? SharedStorageMigrationError == .malformedLegacyConfiguration)
    #expect(outcome.storage == nil)
    #expect(rawDefaultsValue(for: key) as? [String] == malformed)
    #expect(fixture.sharedMarker == 0)
  }

  @Test func floatingPointCompletionMarkerReportsSetupFailure() {
    let fixture = StartupFixture()
    fixture.sharedSuite.set(
      NSNumber(value: 1.0),
      forKey: Defaults.Keys.sharedStorageMigrationVersion(suite: fixture.sharedSuite).name
    )

    let outcome = fixture.start()

    guard case .setupFailure(let error) = outcome else {
      Issue.record("Expected a setup failure for a floating-point completion marker")
      return
    }
    #expect(error as? SharedStorageReadinessError == .malformedCompletionVersion)
    #expect(fixture.legacyKeychain.readCallCount == 0)
  }

  @Test func unreadableActivationWithReadySharedStoreRepairsRecord() {
    let fixture = StartupFixture()
    let legacy = ServerConfig(id: UUID(), url: "http://legacy.local", version: .v5)
    Defaults[.servers(suite: fixture.legacySuite)] = [legacy]
    fixture.legacySuite.set(
      "current",
      forKey: Defaults.Keys.sharedStorageActivatedVersion(suite: fixture.legacySuite).name
    )
    Defaults[.servers(suite: fixture.sharedSuite)] = []
    Defaults[.sharedStorageMigrationVersion(suite: fixture.sharedSuite)] = SharedStorageValidation.currentVersion

    let outcome = fixture.start()

    guard case .shared(let storage, let activatedNow) = outcome else {
      Issue.record("Expected verified shared storage to win")
      return
    }
    #expect(activatedNow)
    #expect(storage.loadServers().isEmpty)
    #expect(fixture.legacyKeychain.readCallCount == 0)
    #expect(fixture.activationRecord == SharedStorageValidation.currentVersion)
  }

  @Test func unreadableActivationWithPendingSharedStoreReportsSetupFailureWithoutMigration() {
    let fixture = StartupFixture()
    fixture.legacySuite.set(
      "current",
      forKey: Defaults.Keys.sharedStorageActivatedVersion(suite: fixture.legacySuite).name
    )

    let outcome = fixture.start()

    guard case .setupFailure(let error) = outcome else {
      Issue.record("Expected a setup failure for unreadable history with pending shared data")
      return
    }
    #expect(error as? SharedStorageMigrationError == .malformedActivationRecord)
    #expect(fixture.sharedMarker == 0)
    #expect(fixture.legacyKeychain.readCallCount == 0)
  }

  @Test func negativeActivationRecordReportsSetupFailureWithoutMigration() {
    let fixture = StartupFixture()
    fixture.legacySuite.set(
      -1,
      forKey: Defaults.Keys.sharedStorageActivatedVersion(suite: fixture.legacySuite).name
    )

    let outcome = fixture.start()

    guard case .setupFailure(let error) = outcome else {
      Issue.record("Expected a setup failure for a negative activation record")
      return
    }
    #expect(error as? SharedStorageMigrationError == .malformedActivationRecord)
    #expect(fixture.sharedMarker == 0)
  }

  // MARK: - Unavailable shared environment

  @Test func unavailableAppGroupWithoutActivationUsesValidatedLegacyStorage() {
    let fixture = StartupFixture()
    let server = ServerConfig(id: UUID(), url: "http://legacy.local", version: .v6)
    Defaults[.servers(suite: fixture.legacySuite)] = [server]
    fixture.sharedStorage.locationError = StartupTestError.sharedLocationUnavailable

    let outcome = fixture.start()

    guard case .legacy(let storage, let cause) = outcome else {
      Issue.record("Expected legacy storage when the App Group is unavailable")
      return
    }
    #expect(cause as? StartupTestError == .sharedLocationUnavailable)
    #expect(storage.loadServers().map(\.id) == [server.id])
    #expect(fixture.sharedStorage.keychainCallCount == 0)
  }

  @Test func unavailableAppGroupAfterActivationReportsSetupFailure() {
    let fixture = StartupFixture()
    Defaults[.sharedStorageActivatedVersion(suite: fixture.legacySuite)] = SharedStorageValidation.currentVersion
    fixture.sharedStorage.locationError = StartupTestError.sharedLocationUnavailable

    let outcome = fixture.start()

    guard case .setupFailure(let error) = outcome else {
      Issue.record("Expected a setup failure when activated shared storage cannot be reopened")
      return
    }
    #expect(error as? StartupTestError == .sharedLocationUnavailable)
    #expect(outcome.storage == nil)
  }

  @Test func unavailableSharedKeychainAfterActivationReportsSetupFailure() {
    let fixture = StartupFixture()
    Defaults[.sharedStorageActivatedVersion(suite: fixture.legacySuite)] = SharedStorageValidation.currentVersion
    Defaults[.servers(suite: fixture.sharedSuite)] = []
    Defaults[.sharedStorageMigrationVersion(suite: fixture.sharedSuite)] = SharedStorageValidation.currentVersion
    fixture.sharedStorage.keychainError = StartupTestError.sharedKeychainUnavailable

    let outcome = fixture.start()

    guard case .setupFailure(let error) = outcome else {
      Issue.record("Expected a setup failure when the shared Keychain is unavailable")
      return
    }
    #expect(error as? StartupTestError == .sharedKeychainUnavailable)
    #expect(fixture.activationRecord == SharedStorageValidation.currentVersion)

    fixture.sharedStorage.locationError = StartupTestError.sharedLocationUnavailable

    #expect(fixture.start().status == .recovery)
  }

  @Test func readySharedStoreWithUnavailableKeychainDoesNotActivateOrBlockLaterLegacyFallback() {
    let fixture = StartupFixture()
    let server = ServerConfig(id: UUID(), url: "http://legacy.local", version: .v6)
    Defaults[.servers(suite: fixture.legacySuite)] = [server]
    Defaults[.servers(suite: fixture.sharedSuite)] = [server]
    Defaults[.sharedStorageMigrationVersion(suite: fixture.sharedSuite)] = SharedStorageValidation.currentVersion
    fixture.sharedStorage.keychainError = StartupTestError.sharedKeychainUnavailable

    let first = fixture.start()

    guard case .legacy(let legacyStorage, let error) = first else {
      Issue.record("Expected validated legacy storage before shared storage was activated")
      return
    }
    #expect(error as? StartupTestError == .sharedKeychainUnavailable)
    #expect(legacyStorage.loadServers().map(\.id) == [server.id])
    #expect(fixture.sharedMarker == SharedStorageValidation.currentVersion)
    #expect(fixture.activationRecord == 0)
    let activationKey = Defaults.Keys.sharedStorageActivatedVersion(suite: fixture.legacySuite).name
    #expect(fixture.legacySuite.persistentDomain(forName: fixture.legacySuiteName)?[activationKey] == nil)

    fixture.sharedStorage.locationError = StartupTestError.sharedLocationUnavailable

    let retry = fixture.start()

    guard case .legacy(let storage, _) = retry else {
      Issue.record("Expected legacy fallback because shared storage was never activated")
      return
    }
    #expect(storage.loadServers().map(\.id) == [server.id])
  }

  @Test func readySharedStoreWithUnavailableKeychainDoesNotRepairUnreadableActivationRecord() {
    let fixture = StartupFixture()
    let activationKey = Defaults.Keys.sharedStorageActivatedVersion(suite: fixture.legacySuite).name
    fixture.legacySuite.set("current", forKey: activationKey)
    Defaults[.servers(suite: fixture.sharedSuite)] = []
    Defaults[.sharedStorageMigrationVersion(suite: fixture.sharedSuite)] = SharedStorageValidation.currentVersion
    fixture.sharedStorage.keychainError = StartupTestError.sharedKeychainUnavailable

    let outcome = fixture.start()

    guard case .setupFailure(let error) = outcome else {
      Issue.record("Expected a setup failure when the ready shared Keychain is unavailable")
      return
    }
    #expect(error as? StartupTestError == .sharedKeychainUnavailable)
    #expect(fixture.legacySuite.string(forKey: activationKey) == "current")

    fixture.sharedStorage.locationError = StartupTestError.sharedLocationUnavailable

    #expect(fixture.start().status == .recovery)
  }
}

// MARK: - Test Support

private enum StartupTestError: Error, Equatable {
  case sharedLocationUnavailable
  case sharedKeychainUnavailable
  case credentialCopyFailed
}

@MainActor
private final class StartupFixture {
  let legacySuite: UserDefaults
  let sharedSuite: UserDefaults
  let legacySuiteName: String
  let sharedSuiteName: String
  let legacyKeychain = MockKeychainManager()
  let sharedKeychain = MockKeychainManager()
  let sharedStorage: StubSharedStorage
  let migrator: StorageLegacyMigrator

  init() {
    let legacy = TestDefaults.makeNamedSuite()
    let shared = TestDefaults.makeNamedSuite()
    legacySuite = legacy.suite
    legacySuiteName = legacy.name
    sharedSuite = shared.suite
    sharedSuiteName = shared.name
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

  var sharedMarker: Int {
    Defaults[.sharedStorageMigrationVersion(suite: sharedSuite)]
  }

  var activationRecord: Int {
    Defaults[.sharedStorageActivatedVersion(suite: legacySuite)]
  }

  /// Models an interrupted launch after publishing completion but before activation.
  func completeCopyWithoutActivation() throws {
    try StorageLegacyCopyEngine(
      legacySuite: legacySuite,
      legacySuiteName: legacySuiteName,
      sharedSuite: sharedSuite,
      sharedSuiteName: sharedSuiteName,
      legacyKeychain: legacyKeychain,
      sharedKeychain: sharedKeychain
    ).refreshBeforeActivation()
  }

  func start() -> AppStorageStartup.Outcome {
    startup().start()
  }

  func startup() -> AppStorageStartup {
    AppStorageStartup(
      migrator: migrator,
      legacySuite: legacySuite,
      legacySuiteName: legacySuiteName,
      legacyKeychain: legacyKeychain
    )
  }
}

// MARK: - Migration mapping

/// Reference error to check cause identity after startup mapping.
private final class StartupMappingError: Error {}

@MainActor
@Suite("AppStorageStartup migration mapping")
struct AppStorageStartupMigrationMappingTests {
  @MainActor
  private final class MappingFixture {
    let legacy = TestDefaults.makeNamedSuite()
    let keychain = MockKeychainManager()
    let writer = MockConnectionStore()
    let migrator = MockStorageLegacyMigrator()

    var startup: AppStorageStartup {
      AppStorageStartup(
        migrator: migrator,
        legacySuite: legacy.suite,
        legacySuiteName: legacy.name,
        legacyKeychain: keychain
      )
    }

    func storeServer(_ server: ServerConfig, credential: String? = nil) {
      Defaults[.servers(suite: legacy.suite)] = [server]
      if let credential {
        keychain.storedCredentials[server.id.uuidString] = credential
      }
    }
  }

  @Test func alreadyActiveMapsToSharedWithoutActivation() {
    let fixture = MappingFixture()
    fixture.migrator.resultStub = .success(.alreadyActive(fixture.writer))

    let outcome = fixture.startup.start()

    guard case .shared(let storage, let activatedNow) = outcome else {
      Issue.record("Expected shared storage")
      return
    }
    #expect(!activatedNow)
    // Cast outside #expect to avoid a Swift 6.4.0 SILGen crash.
    let deliversWriter = (storage as AnyObject) === fixture.writer
    #expect(deliversWriter)
    #expect(outcome.status == .shared)
    #expect(fixture.migrator.runIfNeededCallCount == 1)
  }

  @Test func activatedNowMapsToSharedActivation() {
    let fixture = MappingFixture()
    fixture.migrator.resultStub = .success(.activatedNow(fixture.writer))

    let outcome = fixture.startup.start()

    guard case .shared(let storage, let activatedNow) = outcome else {
      Issue.record("Expected shared storage")
      return
    }
    #expect(activatedNow)
    #expect(outcome.activatedNow)
    let deliversWriter = (storage as AnyObject) === fixture.writer
    #expect(deliversWriter)
    #expect(fixture.migrator.runIfNeededCallCount == 1)
  }

  @Test func beforeActivationUsesValidatedWritableLegacyFallback() throws {
    let fixture = MappingFixture()
    let server = ServerConfig(label: "Home", url: "http://home.local", version: .v6)
    fixture.storeServer(server, credential: "legacy-secret")
    let cause = StartupMappingError()
    fixture.migrator.resultStub = .failure(StorageLegacyMigrationFailure.beforeActivation(cause: cause))

    let outcome = fixture.startup.start()

    guard case .legacy(let storage, let problem) = outcome else {
      Issue.record("Expected validated legacy fallback")
      return
    }
    // Cast outside #expect to avoid the same compiler crash.
    let problemIsCause = (problem as AnyObject) === cause
    #expect(problemIsCause)
    #expect(storage.loadServers().map(\.id) == [server.id])
    #expect(try storage.readCredential(for: server.id) == "legacy-secret")
    #expect(outcome.status == .legacy)
    #expect(fixture.migrator.runIfNeededCallCount == 1)
    #expect(Defaults[.sharedStorageActivatedVersion(suite: fixture.legacy.suite)] == 0)
  }

  @Test func beforeActivationRefusesFallbackForAnActivatedSuite() {
    let fixture = MappingFixture()
    fixture.storeServer(
      ServerConfig(label: "Home", url: "http://home.local", version: .v6), credential: "legacy-secret")
    Defaults[.sharedStorageActivatedVersion(suite: fixture.legacy.suite)] = SharedStorageValidation.currentVersion
    let cause = StartupMappingError()
    fixture.migrator.resultStub = .failure(StorageLegacyMigrationFailure.beforeActivation(cause: cause))

    let outcome = fixture.startup.start()

    guard case .setupFailure(let error) = outcome else {
      Issue.record("Expected recovery instead of writable fallback for an activated suite")
      return
    }
    let errorIsCause = (error as AnyObject) === cause
    #expect(errorIsCause, "the original failure cause is retained")
    #expect(outcome.status == .recovery)
    #expect(outcome.storage == nil)
    #expect(fixture.keychain.readCallCount == 0)
    #expect(fixture.migrator.runIfNeededCallCount == 1)
  }

  @Test func beforeActivationRefusesFallbackWithUnreadableActivation() {
    let fixture = MappingFixture()
    let activationKey = Defaults.Keys.sharedStorageActivatedVersion(suite: fixture.legacy.suite).name
    fixture.legacy.suite.set("current", forKey: activationKey)
    fixture.migrator.resultStub = .failure(
      StorageLegacyMigrationFailure.beforeActivation(cause: StartupMappingError())
    )

    let outcome = fixture.startup.start()

    guard case .setupFailure(let error) = outcome else {
      Issue.record("Expected recovery for unreadable activation history")
      return
    }
    #expect(error as? SharedStorageMigrationError == .malformedActivationRecord)
    #expect(outcome.status == .recovery)
    #expect(outcome.storage == nil)
    #expect(fixture.legacy.suite.string(forKey: activationKey) == "current", "the record stays as evidence")
    #expect(fixture.keychain.readCallCount == 0)
    #expect(fixture.migrator.runIfNeededCallCount == 1)
  }

  @Test func beforeActivationWithMalformedLegacyRecovers() {
    let fixture = MappingFixture()
    setRawDefaultsValue("not-an-array", for: Defaults.Keys.servers(suite: fixture.legacy.suite))
    fixture.migrator.resultStub = .failure(
      StorageLegacyMigrationFailure.beforeActivation(cause: StartupMappingError())
    )

    let outcome = fixture.startup.start()

    guard case .setupFailure(let error) = outcome else {
      Issue.record("Expected recovery for a malformed legacy list")
      return
    }
    #expect(error as? SharedStorageMigrationError == .malformedLegacyConfiguration)
    #expect(outcome.storage == nil)
    #expect(fixture.migrator.runIfNeededCallCount == 1)
  }

  @Test func recoveryRequiredNeverAllowsLegacyFallback() {
    let fixture = MappingFixture()
    fixture.storeServer(
      ServerConfig(label: "Home", url: "http://home.local", version: .v6), credential: "secret")
    let cause = StartupMappingError()
    fixture.migrator.resultStub = .failure(StorageLegacyMigrationFailure.recoveryRequired(cause: cause))

    let outcome = fixture.startup.start()

    guard case .setupFailure(let error) = outcome else {
      Issue.record("Expected recovery")
      return
    }
    let errorIsCause = (error as AnyObject) === cause
    #expect(errorIsCause)
    #expect(outcome.status == .recovery)
    #expect(outcome.storage == nil)
    #expect(fixture.migrator.runIfNeededCallCount == 1)
  }

  @Test func unexpectedErrorRecoversWithItsOwnCause() {
    let fixture = MappingFixture()
    fixture.storeServer(
      ServerConfig(label: "Home", url: "http://home.local", version: .v6), credential: "secret")
    let cause = StartupMappingError()
    fixture.migrator.resultStub = .failure(cause)

    let outcome = fixture.startup.start()

    guard case .setupFailure(let error) = outcome else {
      Issue.record("Expected recovery for an unexpected error")
      return
    }
    let errorIsCause = (error as AnyObject) === cause
    #expect(errorIsCause)
    #expect(outcome.storage == nil)
    #expect(fixture.migrator.runIfNeededCallCount == 1)
  }
}

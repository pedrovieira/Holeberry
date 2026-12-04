import Defaults
import Foundation
import HoleberryCoreTestSupport
import Testing

@testable import HoleberryCore

@MainActor
@Suite("TempUnblockStore")
struct TempUnblockStoreTests {
  private func expectRecordEquals(_ actual: TempUnblockRecord, _ expected: TempUnblockRecord) {
    #expect(actual.domain == expected.domain)
    #expect(actual.uuid == expected.uuid)
    #expect(actual.startDateUTC == expected.startDateUTC)
    #expect(actual.durationSeconds == expected.durationSeconds)
    #expect(actual.pendingRemoval == expected.pendingRemoval)
    #expect(actual.retryCount == expected.retryCount)
  }

  // MARK: - Compatibility

  @Test("loads existing arrays with all fields")
  func loadsExistingArraysWithAllFields() {
    let suite = TestDefaults.makeSuite()
    let serverID = UUID()

    let records = [
      TempUnblockRecord(
        domain: "Example.COM",
        uuid: "token-1",
        startDateUTC: Date(timeIntervalSince1970: 1_700_000_000),
        durationSeconds: 3_600,
        pendingRemoval: true,
        retryCount: 2
      ),
      TempUnblockRecord(
        domain: "mixed.Case.Example",
        uuid: "token-2",
        startDateUTC: Date(timeIntervalSince1970: 1_700_000_500),
        durationSeconds: 604_800,
        pendingRemoval: false,
        retryCount: 0
      )
    ]
    Defaults[.tempUnblocks(for: serverID, suite: suite)] = records

    let storage = ConcreteTempUnblockStore(suite: suite)

    let loadedRecords = storage.loadTemporaryUnblocks(for: serverID)
    #expect(loadedRecords.count == 2)
    for (index, expected) in records.enumerated() {
      expectRecordEquals(loadedRecords[index], expected)
    }
    // A missing server key reads as empty.
    #expect(storage.loadTemporaryUnblocks(for: UUID()).isEmpty)
  }

  @Test("save uses existing keys and persists empty arrays")
  func saveUsesExistingKeys() {
    let suite = TestDefaults.makeSuite()
    let storage = ConcreteTempUnblockStore(suite: suite)
    let serverID = UUID()
    let record = TempUnblockRecord(
      domain: "save.example",
      uuid: "token-save",
      startDateUTC: Date(timeIntervalSince1970: 1_700_001_000),
      durationSeconds: 300,
      pendingRemoval: true,
      retryCount: 1
    )

    storage.saveTemporaryUnblocks([record], for: serverID)

    let savedRecords: [TempUnblockRecord] = Defaults[.tempUnblocks(for: serverID, suite: suite)]
    #expect(savedRecords.count == 1)
    expectRecordEquals(savedRecords[0], record)

    // Replacing with an empty array persists an empty array under the same key.
    storage.saveTemporaryUnblocks([], for: serverID)
    #expect(Defaults[.tempUnblocks(for: serverID, suite: suite)].isEmpty)
    #expect(suite.object(forKey: "tempUnblocks-\(serverID.uuidString)") != nil)
  }

  @Test("loads read the current backing store")
  func loadsReadCurrentBackingStore() {
    let suite = TestDefaults.makeSuite()
    let storage = ConcreteTempUnblockStore(suite: suite)
    let serverID = UUID()
    #expect(storage.loadTemporaryUnblocks(for: serverID).isEmpty)

    let records = [
      TempUnblockRecord(
        domain: "external.example",
        uuid: "token-external",
        startDateUTC: Date(timeIntervalSince1970: 1_700_002_000),
        durationSeconds: 120
      )
    ]
    Defaults[.tempUnblocks(for: serverID, suite: suite)] = records

    let loadedRecords = storage.loadTemporaryUnblocks(for: serverID)
    #expect(loadedRecords.count == 1)
    expectRecordEquals(loadedRecords[0], records[0])
  }

  // MARK: - Separation

  @Test("separates suites and server records")
  func separatesSuitesAndServerRecords() {
    let suite = TestDefaults.makeSuite()
    let otherSuite = TestDefaults.makeSuite()
    let firstID = UUID()
    let secondID = UUID()

    let otherSuiteSentinelRecords = [
      TempUnblockRecord(
        domain: "other-suite-sentinel.example",
        uuid: "other-sentinel",
        startDateUTC: Date(timeIntervalSince1970: 1_700_003_000),
        durationSeconds: 60
      )
    ]
    Defaults[.tempUnblocks(for: firstID, suite: otherSuite)] = otherSuiteSentinelRecords

    let secondIDRecords = [
      TempUnblockRecord(
        domain: "second-server.example",
        uuid: "second-token",
        startDateUTC: Date(timeIntervalSince1970: 1_700_004_000),
        durationSeconds: 7200,
        retryCount: 3
      )
    ]
    Defaults[.tempUnblocks(for: secondID, suite: suite)] = secondIDRecords

    let storage = ConcreteTempUnblockStore(suite: suite)

    let newRecord = TempUnblockRecord(
      domain: "first-server.example",
      uuid: "first-token",
      startDateUTC: Date(timeIntervalSince1970: 1_700_005_000),
      durationSeconds: 600
    )
    storage.saveTemporaryUnblocks([newRecord], for: firstID)

    // The assigned suite alone changes; the other suite keeps its sentinel.
    let firstRecords: [TempUnblockRecord] = Defaults[.tempUnblocks(for: firstID, suite: suite)]
    #expect(firstRecords.count == 1)
    expectRecordEquals(firstRecords[0], newRecord)
    let untouchedSentinel: [TempUnblockRecord] = Defaults[.tempUnblocks(for: firstID, suite: otherSuite)]
    #expect(untouchedSentinel.count == 1)
    expectRecordEquals(untouchedSentinel[0], otherSuiteSentinelRecords[0])

    // Another server's records are intact.
    let secondRecords: [TempUnblockRecord] = Defaults[.tempUnblocks(for: secondID, suite: suite)]
    #expect(secondRecords.count == 1)
    expectRecordEquals(secondRecords[0], secondIDRecords[0])
    #expect(storage.loadTemporaryUnblocks(for: secondID).count == 1)
  }

  @Test("remove deletes only the given server's key")
  func removeTemporaryUnblocksDeletesKey() {
    let namedSuite = TestDefaults.makeNamedSuite()
    let suite = namedSuite.suite
    let storage = ConcreteTempUnblockStore(suite: suite)
    let serverA = UUID()
    let serverB = UUID()
    let recordA = TempUnblockRecord(
      domain: "remove-a.example",
      uuid: "token-a",
      startDateUTC: Date(timeIntervalSince1970: 1_700_006_000),
      durationSeconds: 600
    )
    let recordB = TempUnblockRecord(
      domain: "remove-b.example",
      uuid: "token-b",
      startDateUTC: Date(timeIntervalSince1970: 1_700_006_500),
      durationSeconds: 900
    )

    storage.saveTemporaryUnblocks([recordA], for: serverA)
    storage.saveTemporaryUnblocks([recordB], for: serverB)
    #expect(suite.object(forKey: "tempUnblocks-\(serverA.uuidString)") != nil)

    storage.removeTemporaryUnblocks(for: serverA)

    #expect(storage.loadTemporaryUnblocks(for: serverA).isEmpty)
    #expect(storage.loadTemporaryUnblocks(for: serverB).count == 1)
    // `Defaults.Key` registers its default in the suite, so the merged search
    // list still reports the empty default. The persistent domain shows the
    // key itself was removed.
    #expect(suite.persistentDomain(forName: namedSuite.name)?["tempUnblocks-\(serverA.uuidString)"] == nil)
    #expect(suite.persistentDomain(forName: namedSuite.name)?["tempUnblocks-\(serverB.uuidString)"] != nil)
  }

  // MARK: - Read isolation

  @Test("temporary records read only the injected suite", arguments: [true, false])
  func temporaryUnblocksUseOnlyInjectedSuite(intendedStorePopulated: Bool) {
    let suite = TestDefaults.makeSuite()
    let otherSuite = TestDefaults.makeSuite()
    let serverID = UUID()
    let intended = [
      TempUnblockRecord(
        domain: "Intended.Example",
        uuid: "intended-token",
        startDateUTC: Date(timeIntervalSince1970: 1_700_009_000),
        durationSeconds: 900,
        pendingRemoval: true,
        retryCount: 2
      ),
      TempUnblockRecord(
        domain: "Second.Example",
        uuid: "second-token",
        startDateUTC: Date(timeIntervalSince1970: 1_700_009_500),
        durationSeconds: 3_600
      )
    ]
    let decoy = [
      TempUnblockRecord(
        domain: "decoy.example",
        uuid: "decoy-token",
        startDateUTC: Date(timeIntervalSince1970: 1_600_000_000),
        durationSeconds: 60
      )
    ]
    Defaults[.tempUnblocks(for: serverID, suite: otherSuite)] = decoy
    if intendedStorePopulated {
      Defaults[.tempUnblocks(for: serverID, suite: suite)] = intended
    }
    let storage = ConcreteTempUnblockStore(suite: suite)

    let loaded = storage.loadTemporaryUnblocks(for: serverID)

    if intendedStorePopulated {
      #expect(loaded.count == intended.count)
      for (index, expected) in intended.enumerated() where index < loaded.count {
        expectRecordEquals(loaded[index], expected)
      }
    } else {
      #expect(
        loaded.isEmpty,
        "temporary records must never fall back to another suite")
    }
  }
}

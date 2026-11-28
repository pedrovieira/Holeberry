import Foundation
import Testing

@testable import HoleberryCore

@MainActor
@Suite("TempUnblockRecordStore")
struct TempUnblockRecordStoreTests {
  private let serverID = UUID()

  private func record(
    _ domain: String, token: String, duration: TimeInterval = 300, pendingRemoval: Bool = false
  ) -> TempUnblockRecord {
    TempUnblockRecord(
      domain: domain, uuid: token, startDateUTC: Date(), durationSeconds: duration,
      pendingRemoval: pendingRemoval)
  }

  @Test func readsTheRecordsOfItsOwnServer() {
    let storage = MockAppStorage()
    let other = UUID()
    storage.temporaryUnblocks[serverID] = [record("a.com", token: "a")]
    storage.temporaryUnblocks[other] = [record("b.com", token: "b")]

    let store = TempUnblockRecordStore(serverID: serverID, storage: storage)

    #expect(store.all().map(\.uuid) == ["a"])
  }

  @Test func upsertInsertsAnAbsentRecord() {
    let storage = MockAppStorage()
    let store = TempUnblockRecordStore(serverID: serverID, storage: storage)
    let inserted = record("a.com", token: "a")

    store.upsert(inserted)

    #expect(store.all() == [inserted])
  }

  @Test func upsertReplacesByTokenWithoutDisturbingNeighbours() {
    let storage = MockAppStorage()
    let store = TempUnblockRecordStore(serverID: serverID, storage: storage)
    store.upsert(record("keep.com", token: "keep"))
    store.upsert(record("renew.com", token: "renew"))

    store.upsert(record("renew.com", token: "renew", duration: 3600))

    #expect(store.all().map(\.uuid) == ["keep", "renew"])
    #expect(store.all().first { $0.uuid == "renew" }?.durationSeconds == 3600)
    #expect(store.all().first { $0.uuid == "keep" }?.durationSeconds == 300)
  }

  /// The guarantee that replaced the retired-connection write guard: a write
  /// reaches only the records it names, never the list the writer remembers.
  @Test func upsertKeepsRecordsAnotherStoreForTheSameServerWrote() {
    let storage = MockAppStorage()
    let first = TempUnblockRecordStore(serverID: serverID, storage: storage)
    let second = TempUnblockRecordStore(serverID: serverID, storage: storage)

    first.upsert(record("first.com", token: "first"))
    second.upsert(record("second.com", token: "second"))
    first.upsert(record("first.com", token: "first", duration: 600))

    #expect(first.all().map(\.uuid) == ["first", "second"])
  }

  @Test func removeAllDropsOnlyMatchingRecords() {
    let storage = MockAppStorage()
    let store = TempUnblockRecordStore(serverID: serverID, storage: storage)
    store.upsert(record("a.com", token: "a"))
    store.upsert(record("b.com", token: "b"))

    store.removeAll { $0.uuid == "a" }

    #expect(store.all().map(\.uuid) == ["b"])
  }

  @Test func writesStayInsideTheServerKey() {
    let storage = MockAppStorage()
    let other = UUID()
    storage.temporaryUnblocks[other] = [record("theirs.com", token: "theirs")]
    let store = TempUnblockRecordStore(serverID: serverID, storage: storage)

    store.upsert(record("mine.com", token: "mine"))
    store.removeAll { _ in false }

    #expect(storage.temporaryUnblocks[other]?.map(\.uuid) == ["theirs"])
    #expect(storage.saveTemporaryUnblocksLastArgs?.serverID == serverID)
  }

  @Test func replaceAllWritesTheGivenList() {
    let storage = MockAppStorage()
    storage.temporaryUnblocks[serverID] = [record("old.com", token: "old")]
    let store = TempUnblockRecordStore(serverID: serverID, storage: storage)

    store.replaceAll([record("normalized.com", token: "old")])

    #expect(store.all().map(\.domain) == ["normalized.com"])
  }

  @Test func mutationWithoutAChangeDoesNotWrite() {
    let storage = MockAppStorage()
    let store = TempUnblockRecordStore(serverID: serverID, storage: storage)
    store.upsert(record("a.com", token: "a"))
    let writesAfterInsert = storage.saveTemporaryUnblocksCallCount

    store.removeAll { $0.uuid == "absent" }

    #expect(storage.saveTemporaryUnblocksCallCount == writesAfterInsert)
  }
}

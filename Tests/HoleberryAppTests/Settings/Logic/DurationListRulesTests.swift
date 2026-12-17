import Foundation
import HoleberryCore
import Testing

@Suite("DurationListRules")
struct DurationListRulesTests {
  private func makeEntries(count: Int) -> [UnblockDurationEntry] {
    (0..<count).map { index in
      UnblockDurationEntry(seconds: TimeInterval(index + 100))
    }
  }

  private func makeThreeEntries() -> [UnblockDurationEntry] {
    [
      UnblockDurationEntry(seconds: 10),
      UnblockDurationEntry(seconds: 20),
      UnblockDurationEntry(seconds: 30)
    ]
  }

  @Test func defaultEntriesAreAtDefaults() {
    #expect(DurationListRules.isAtDefaults(UnblockDurationEntry.defaultEntries))
  }

  @Test func reorderedDefaultsAreNotAtDefaults() {
    let reordered = Array(UnblockDurationEntry.defaultEntries.reversed())
    #expect(!DurationListRules.isAtDefaults(reordered))
  }

  @Test func reAddedDefaultIsNotAtDefaultsBecauseItsIDChanges() {
    let list = [
      UnblockDurationEntry(id: UnblockDurationEntry.default10sID, seconds: 10),
      UnblockDurationEntry(seconds: 30),
      UnblockDurationEntry(id: UnblockDurationEntry.default5mID, seconds: 300)
    ]
    #expect(list.map(\.seconds) == UnblockDurationEntry.defaultEntries.map(\.seconds))
    #expect(!DurationListRules.isAtDefaults(list))
  }

  @Test func emptyListIsNotAtDefaults() {
    #expect(!DurationListRules.isAtDefaults([]))
  }

  @Test func resetToDefaultsReturnsStableDefaultEntries() {
    let reset = DurationListRules.resetToDefaults()
    #expect(reset == UnblockDurationEntry.defaultEntries)
    #expect(
      reset.map(\.id) == [
        UnblockDurationEntry.default10sID,
        UnblockDurationEntry.default30sID,
        UnblockDurationEntry.default5mID
      ])
  }

  @Test func canAddStopsAtMaximumCount() {
    #expect(DurationListRules.canAdd(makeEntries(count: 9)))
    #expect(!DurationListRules.canAdd(makeEntries(count: 10)))
    #expect(!DurationListRules.canAdd(makeEntries(count: 11)))
  }

  @Test func addingAppendsAtEndWithNewID() {
    let list = [
      UnblockDurationEntry(seconds: 300),
      UnblockDurationEntry(seconds: 10)
    ]
    let added = DurationListRules.adding(seconds: 45, to: list)
    #expect(added.count == 3)
    #expect(added.map(\.seconds) == [300, 10, 45])
    #expect(added.last != nil)
    #expect(added.last?.id != list[0].id)
    #expect(added.last?.id != list[1].id)
  }

  @Test func addingExistingSecondsLeavesListUnchanged() {
    let list = UnblockDurationEntry.defaultEntries
    #expect(DurationListRules.adding(seconds: 30, to: list) == list)
  }

  @Test func addingAtMaximumCountLeavesListUnchanged() {
    let list = makeEntries(count: 10)
    #expect(DurationListRules.adding(seconds: 999, to: list) == list)
  }

  @Test func addingToEmptyListCreatesOneEntry() {
    let result = DurationListRules.adding(seconds: 90, to: [])
    #expect(result.count == 1)
    #expect(result.first?.seconds == 90)
  }

  @Test func missingDefaultsIsEmptyForCompleteDefaults() {
    #expect(DurationListRules.missingDefaults(in: UnblockDurationEntry.defaultEntries).isEmpty)
  }

  @Test func missingDefaultsReturnsOnlyDeletedDefault() {
    let remaining = UnblockDurationEntry.defaultEntries.filter { $0.id != UnblockDurationEntry.default30sID }
    #expect(DurationListRules.missingDefaults(in: remaining) == [UnblockDurationEntry.defaultEntries[1]])
  }

  @Test func customEntryWithDefaultSecondsHidesThatDefault() {
    let list = [
      UnblockDurationEntry(seconds: 10),
      UnblockDurationEntry(seconds: 45)
    ]
    let missing = DurationListRules.missingDefaults(in: list)
    #expect(
      missing == [
        UnblockDurationEntry.defaultEntries[1],
        UnblockDurationEntry.defaultEntries[2]
      ])
  }

  @Test func missingDefaultsOnEmptyListReturnsAllDefaults() {
    #expect(DurationListRules.missingDefaults(in: []) == UnblockDurationEntry.defaultEntries)
  }

  @Test func reAddingDefaultAppendsCopyWithNewID() {
    let default30 = UnblockDurationEntry.defaultEntries[1]
    let list = [
      UnblockDurationEntry.defaultEntries[0],
      UnblockDurationEntry.defaultEntries[2]
    ]
    let result = DurationListRules.reAdding(default30, to: list)
    #expect(result.count == 3)
    #expect(Array(result.prefix(2)) == list)
    #expect(result.last?.seconds == 30)
    #expect(result.last?.id != default30.id)
  }

  @Test func reAddingDefaultAtMaximumCountLeavesListUnchanged() {
    let list = makeEntries(count: 10)
    let defaultEntry = UnblockDurationEntry.defaultEntries[1]
    #expect(DurationListRules.reAdding(defaultEntry, to: list) == list)
  }

  @Test func movingEntryDownTakesTargetSlot() {
    let list = makeThreeEntries()
    let moved = DurationListRules.moving(from: list[0].id, to: list[2].id, in: list)
    #expect(moved == [list[1], list[2], list[0]])
  }

  @Test func movingEntryUpTakesTargetSlot() {
    let list = makeThreeEntries()
    let moved = DurationListRules.moving(from: list[2].id, to: list[0].id, in: list)
    #expect(moved == [list[2], list[0], list[1]])
  }

  @Test func movingAdjacentEntriesSwapsThem() {
    let list = makeThreeEntries()
    #expect(
      DurationListRules.moving(from: list[0].id, to: list[1].id, in: list) == [list[1], list[0], list[2]])
    #expect(
      DurationListRules.moving(from: list[1].id, to: list[0].id, in: list) == [list[1], list[0], list[2]])
  }

  @Test func movingWithSameOrUnknownIDsLeavesListUnchanged() {
    let list = makeThreeEntries()
    #expect(DurationListRules.moving(from: list[0].id, to: list[0].id, in: list) == list)
    #expect(DurationListRules.moving(from: UUID(), to: list[1].id, in: list) == list)
    #expect(DurationListRules.moving(from: list[0].id, to: UUID(), in: list) == list)
  }

  @Test func movingDoesNotDedupeEntriesWithEqualSeconds() {
    let first = UnblockDurationEntry(seconds: 30)
    let second = UnblockDurationEntry(seconds: 30)
    let third = UnblockDurationEntry(seconds: 60)
    let list = [first, second, third]
    let moved = DurationListRules.moving(from: first.id, to: third.id, in: list)
    #expect(moved == [second, third, first])
    #expect(moved.count == 3)
  }

  @Test func deleteTitleFormatsPendingEntryOrReturnsEmpty() {
    #expect(DurationListRules.deleteTitle(for: nil).isEmpty)
    #expect(DurationListRules.deleteTitle(for: UnblockDurationEntry(seconds: 300)) == "Delete 5 minutes?")
  }
}

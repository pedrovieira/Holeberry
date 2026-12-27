import Testing

@testable import HoleberryCore

@Suite("NetworkPathTracker")
struct NetworkPathTrackerTests {
  @Test("the first satisfied path gives no event")
  func firstSatisfiedPathGivesNoEvent() {
    var tracker = NetworkPathTracker<String>()
    #expect(tracker.update(isSatisfied: true, path: "wifi-a") == nil)
  }

  @Test("a first unsatisfied path gives lost")
  func firstUnsatisfiedPathGivesLost() {
    var tracker = NetworkPathTracker<String>()
    #expect(tracker.update(isSatisfied: false, path: "none") == .lost)
  }

  @Test("a second unsatisfied path gives no event")
  func secondUnsatisfiedPathGivesNoEvent() {
    var tracker = NetworkPathTracker<String>()
    #expect(tracker.update(isSatisfied: false, path: "none") == .lost)
    #expect(tracker.update(isSatisfied: false, path: "none-2") == nil)
  }

  @Test("a satisfied path after a lost path gives available")
  func satisfiedPathAfterLostPathGivesAvailable() {
    var tracker = NetworkPathTracker<String>()
    #expect(tracker.update(isSatisfied: true, path: "wifi-a") == nil)
    #expect(tracker.update(isSatisfied: false, path: "none") == .lost)
    #expect(tracker.update(isSatisfied: true, path: "wifi-b") == .available)

    var matchingTracker = NetworkPathTracker<String>()
    #expect(matchingTracker.update(isSatisfied: true, path: "wifi-a") == nil)
    #expect(matchingTracker.update(isSatisfied: false, path: "none") == .lost)
    #expect(matchingTracker.update(isSatisfied: true, path: "wifi-a") == .available)
  }

  @Test("an identical satisfied path gives no event")
  func identicalSatisfiedPathGivesNoEvent() {
    var tracker = NetworkPathTracker<String>()
    #expect(tracker.update(isSatisfied: true, path: "wifi-a") == nil)
    #expect(tracker.update(isSatisfied: true, path: "wifi-a") == nil)
  }

  @Test("a different satisfied path gives available")
  func differentSatisfiedPathGivesAvailable() {
    var tracker = NetworkPathTracker<String>()
    #expect(tracker.update(isSatisfied: true, path: "wifi-a") == nil)
    #expect(tracker.update(isSatisfied: true, path: "wifi-b") == .available)
  }
}

import Combine
import Defaults
import Foundation
import HoleberryCore
import HoleberryCoreTestSupport
import Testing

enum UserDefaultsBackend: CaseIterable, Sendable {
  case inMemory
  case fileBacked

  func makeSuite() -> (name: String, suite: UserDefaults) {
    switch self {
    case .inMemory:
      TestDefaults.makeNamedSuite()
    case .fileBacked:
      TestDefaults.makeFileBackedNamedSuite()
    }
  }
}

private final class WriteNotificationRecorder: NSObject {
  private let lock = NSLock()
  private let suite: UserDefaults
  private let key: String
  private var recordedValues: [Int] = []
  private var didTimeOut = false
  let backgroundWriteStarted = DispatchSemaphore(value: 0)
  let backgroundWriteFinished = DispatchSemaphore(value: 0)

  init(suite: UserDefaults, key: String) {
    self.suite = suite
    self.key = key
  }

  var newValues: [Int] {
    lock.withLock { recordedValues }
  }

  var waitTimedOut: Bool {
    lock.withLock { didTimeOut }
  }

  // KVO uses a runtime key path string, so the block-based API cannot observe it.
  // swiftlint:disable:next block_based_kvo
  override func observeValue(
    forKeyPath keyPath: String?,
    of object: Any?,
    change: [NSKeyValueChangeKey: Any]?,
    context: UnsafeMutableRawPointer?
  ) {
    guard let newValue = change?[.newKey] as? Int else { return }
    let isFirstChange = lock.withLock {
      recordedValues.append(newValue)
      return recordedValues.count == 1
    }
    guard isFirstChange, newValue == 1 else { return }
    nonisolated(unsafe) let suite = suite
    let key = key
    let started = backgroundWriteStarted
    let finished = backgroundWriteFinished
    DispatchQueue.global().async {
      started.signal()
      suite.set(2, forKey: key)
      finished.signal()
    }
    guard started.wait(timeout: .now() + 60) == .success else {
      Issue.record("background write did not start within 60 seconds")
      return
    }
    let timedOut = finished.wait(timeout: .now() + 0.2) == .timedOut
    lock.withLock {
      didTimeOut = timedOut
    }
  }
}

private final class ChangeRecorder: NSObject {
  struct Change {
    let old: Any?
    let new: Any?
  }

  private(set) var changes: [Change] = []
  private(set) var readsDuringCallback: [Any?] = []
  var suite: UserDefaults?

  var lastRead: Any? {
    guard let last = readsDuringCallback.last else { return nil }
    return last
  }

  // KVO uses a runtime key path string, so the block-based API cannot observe it.
  // swiftlint:disable:next block_based_kvo
  override func observeValue(
    forKeyPath keyPath: String?,
    of object: Any?,
    change: [NSKeyValueChangeKey: Any]?,
    context: UnsafeMutableRawPointer?
  ) {
    changes.append(
      Change(
        old: Self.normalized(change?[.oldKey]),
        new: Self.normalized(change?[.newKey])
      )
    )
    if let suite, let keyPath {
      readsDuringCallback.append(Self.normalized(suite.object(forKey: keyPath)))
    }
  }

  private static func normalized(_ value: Any?) -> Any? {
    guard let value, !(value is NSNull) else { return nil }
    return value
  }
}

@Suite("UserDefaults contract")
struct InMemoryUserDefaultsContractTests {
  @Test(arguments: UserDefaultsBackend.allCases)
  func roundTripsEachValueKind(backend: UserDefaultsBackend) throws {
    let (_, suite) = backend.makeSuite()
    let prefix = "contract-\(UUID().uuidString)-"
    let stringKey = prefix + "string"
    let intKey = prefix + "int"
    let doubleKey = prefix + "double"
    let floatKey = prefix + "float"
    let boolKey = prefix + "bool"
    let arrayKey = prefix + "array"
    let dictionaryKey = prefix + "dictionary"
    let dataKey = prefix + "data"
    let dateKey = prefix + "date"
    let urlKey = prefix + "url"

    suite.set("value", forKey: stringKey)
    #expect(suite.string(forKey: stringKey) == "value")
    #expect(suite.object(forKey: stringKey) as? String == "value")

    suite.set(42, forKey: intKey)
    #expect(suite.integer(forKey: intKey) == 42)
    #expect(suite.object(forKey: intKey) as? Int == 42)

    suite.set(2.5, forKey: doubleKey)
    #expect(suite.double(forKey: doubleKey) == 2.5)
    #expect(suite.object(forKey: doubleKey) as? Double == 2.5)

    suite.set(Float(1.25), forKey: floatKey)
    #expect(suite.float(forKey: floatKey) == 1.25)
    #expect(suite.object(forKey: floatKey) as? Float == 1.25)

    suite.set(true, forKey: boolKey)
    #expect(suite.bool(forKey: boolKey))
    #expect(suite.object(forKey: boolKey) as? Bool == true)

    suite.set(["alpha", "beta"], forKey: arrayKey)
    #expect(suite.stringArray(forKey: arrayKey) == ["alpha", "beta"])
    #expect(suite.array(forKey: arrayKey) as? [String] == ["alpha", "beta"])

    suite.set(["name": "holeberry", "count": 2] as [String: Any], forKey: dictionaryKey)
    let dictionary = suite.dictionary(forKey: dictionaryKey)
    #expect(dictionary?["name"] as? String == "holeberry")
    #expect(dictionary?["count"] as? Int == 2)

    let data = Data([1, 2, 3])
    suite.set(data, forKey: dataKey)
    #expect(suite.data(forKey: dataKey) == data)

    let date = Date(timeIntervalSince1970: 1_700_000_000)
    suite.set(date, forKey: dateKey)
    #expect((suite.object(forKey: dateKey) as? Date)?.timeIntervalSince1970 == 1_700_000_000)

    let url = try #require(URL(string: "https://example.com/path?x=1"))
    suite.set(url, forKey: urlKey)
    #expect(suite.url(forKey: urlKey) == url)
    #expect(suite.object(forKey: urlKey) is Data)
  }

  @Test(arguments: UserDefaultsBackend.allCases)
  func booleanReadsAsNumber(backend: UserDefaultsBackend) {
    let (_, suite) = backend.makeSuite()
    let trueKey = "bool-true-\(UUID().uuidString)"
    let falseKey = "bool-false-\(UUID().uuidString)"

    suite.set(true, forKey: trueKey)
    suite.set(false, forKey: falseKey)

    #expect(suite.bool(forKey: trueKey))
    #expect(!suite.bool(forKey: falseKey))
    #expect(suite.integer(forKey: trueKey) == 1)
    #expect(suite.integer(forKey: falseKey) == 0)
    #expect(suite.float(forKey: trueKey) == 1.0)
    #expect(suite.float(forKey: falseKey) == 0.0)
    #expect(suite.double(forKey: trueKey) == 1.0)
    #expect(suite.double(forKey: falseKey) == 0.0)
    #expect(suite.string(forKey: trueKey) == "1")
    #expect(suite.string(forKey: falseKey) == "0")
  }

  @Test(arguments: UserDefaultsBackend.allCases)
  func stringConversions(backend: UserDefaultsBackend) {
    let (_, suite) = backend.makeSuite()
    let intKey = "int-\(UUID().uuidString)"
    let doubleKey = "double-\(UUID().uuidString)"
    let intStringKey = "int-string-\(UUID().uuidString)"
    let doubleStringKey = "double-string-\(UUID().uuidString)"
    let trueStringKey = "true-string-\(UUID().uuidString)"
    let numericStringKey = "numeric-string-\(UUID().uuidString)"

    suite.set(42, forKey: intKey)
    #expect(suite.string(forKey: intKey) == "42")
    #expect(suite.float(forKey: intKey) == 42.0)
    #expect(suite.double(forKey: intKey) == 42.0)
    #expect(suite.bool(forKey: intKey))

    suite.set(2.5, forKey: doubleKey)
    #expect(suite.string(forKey: doubleKey) == "2.5")
    #expect(suite.integer(forKey: doubleKey) == 2)
    #expect(suite.bool(forKey: doubleKey))

    suite.set("42", forKey: intStringKey)
    #expect(suite.integer(forKey: intStringKey) == 42)
    #expect(suite.float(forKey: intStringKey) == 42.0)
    #expect(suite.double(forKey: intStringKey) == 42.0)

    suite.set("1.25", forKey: doubleStringKey)
    #expect(suite.integer(forKey: doubleStringKey) == 0)
    #expect(suite.float(forKey: doubleStringKey) == 1.25)
    #expect(suite.double(forKey: doubleStringKey) == 1.25)

    suite.set("true", forKey: trueStringKey)
    #expect(suite.bool(forKey: trueStringKey))

    suite.set("42", forKey: numericStringKey)
    #expect(!suite.bool(forKey: numericStringKey))
  }

  @Test(arguments: UserDefaultsBackend.allCases)
  func removeFallsBackToRegisteredValue(backend: UserDefaultsBackend) {
    let (name, suite) = backend.makeSuite()
    let key = "registered-\(UUID().uuidString)"

    suite.register(defaults: [key: "fallback"])
    #expect(suite.object(forKey: key) as? String == "fallback")
    #expect(suite.persistentDomain(forName: name)?[key] == nil)

    suite.set("saved", forKey: key)
    #expect(suite.string(forKey: key) == "saved")
    #expect(suite.persistentDomain(forName: name)?[key] as? String == "saved")

    suite.removeObject(forKey: key)
    #expect(suite.string(forKey: key) == "fallback")
    #expect(suite.persistentDomain(forName: name)?[key] == nil)

    suite.set("saved-again", forKey: key)
    suite.set(nil as String?, forKey: key)
    #expect(suite.string(forKey: key) == "fallback")
    #expect(suite.persistentDomain(forName: name)?[key] == nil)
  }

  @Test(arguments: UserDefaultsBackend.allCases)
  func persistentDomainPreservesDistinctCFTypes(backend: UserDefaultsBackend) throws {
    let (name, suite) = backend.makeSuite()
    let intKey = "int-\(UUID().uuidString)"
    let doubleKey = "double-\(UUID().uuidString)"
    let boolKey = "bool-\(UUID().uuidString)"

    suite.set(1, forKey: intKey)
    suite.set(1.0, forKey: doubleKey)
    suite.set(true, forKey: boolKey)

    let domain = try #require(suite.persistentDomain(forName: name))
    let intNumber = try #require(domain[intKey] as? NSNumber)
    #expect(CFGetTypeID(intNumber) == CFNumberGetTypeID())
    #expect(!CFNumberIsFloatType(intNumber))
    #expect(intNumber.intValue == 1)

    let doubleNumber = try #require(domain[doubleKey] as? NSNumber)
    #expect(CFGetTypeID(doubleNumber) == CFNumberGetTypeID())
    #expect(CFNumberIsFloatType(doubleNumber))
    #expect(doubleNumber.doubleValue == 1.0)

    let boolNumber = try #require(domain[boolKey] as? NSNumber)
    #expect(CFGetTypeID(boolNumber) == CFBooleanGetTypeID())
    #expect(boolNumber.boolValue)
  }

  @Test(arguments: UserDefaultsBackend.allCases)
  func keyValueObservingReportsOldAndNewValues(backend: UserDefaultsBackend) throws {
    let (_, suite) = backend.makeSuite()
    let key = "observed-\(UUID().uuidString)"
    let recorder = ChangeRecorder()
    recorder.suite = suite
    suite.addObserver(recorder, forKeyPath: key, options: [.old, .new], context: nil)
    defer { suite.removeObserver(recorder, forKeyPath: key) }

    suite.set("first", forKey: key)
    try #require(recorder.changes.count == 1)
    #expect(recorder.changes[0].old == nil)
    #expect(recorder.changes[0].new as? String == "first")
    #expect(recorder.lastRead as? String == "first")

    suite.set("second", forKey: key)
    try #require(recorder.changes.count == 2)
    #expect(recorder.changes[1].old as? String == "first")
    #expect(recorder.changes[1].new as? String == "second")
    #expect(recorder.lastRead as? String == "second")

    suite.removeObject(forKey: key)
    try #require(recorder.changes.count == 3)
    #expect(recorder.changes[2].old as? String == "second")
    #expect(recorder.changes[2].new == nil)
    #expect(recorder.readsDuringCallback.count == 3)
    #expect(recorder.lastRead == nil)
  }

  @Test(arguments: UserDefaultsBackend.allCases)
  func settingEqualValueBehavesTheSame(backend: UserDefaultsBackend) {
    let (_, suite) = backend.makeSuite()
    let key = "equal-\(UUID().uuidString)"
    let recorder = ChangeRecorder()
    suite.addObserver(recorder, forKeyPath: key, options: [.old, .new], context: nil)
    defer { suite.removeObserver(recorder, forKeyPath: key) }

    suite.set("same", forKey: key)
    #expect(recorder.changes.count == 1)
    #expect(suite.string(forKey: key) == "same")

    suite.set("same", forKey: key)
    #expect(recorder.changes.count == 1)
    #expect(suite.string(forKey: key) == "same")
  }

  @Test(arguments: UserDefaultsBackend.allCases)
  func persistentDomainAndDictionaryRepresentation(backend: UserDefaultsBackend) throws {
    let (name, suite) = backend.makeSuite()
    let storedKey = "stored-\(UUID().uuidString)"
    let replacementKey = "replacement-\(UUID().uuidString)"
    let registeredKey = "registered-\(UUID().uuidString)"

    suite.set("old", forKey: storedKey)
    suite.register(defaults: [registeredKey: "default"])
    #expect(suite.string(forKey: storedKey) == "old")

    suite.setPersistentDomain([replacementKey: "new"], forName: name)
    #expect(suite.object(forKey: storedKey) == nil)
    #expect(suite.string(forKey: replacementKey) == "new")
    #expect(suite.string(forKey: registeredKey) == "default")

    let domain = try #require(suite.persistentDomain(forName: name))
    #expect(domain[storedKey] == nil)
    #expect(domain[replacementKey] as? String == "new")
    #expect(domain[registeredKey] == nil)
    #expect(suite.persistentDomain(forName: "other-\(UUID().uuidString)") == nil)

    let representation = suite.dictionaryRepresentation()
    #expect(representation[replacementKey] as? String == "new")
    #expect(representation[registeredKey] as? String == "default")
    #expect(suite.synchronize())

    suite.removePersistentDomain(forName: name)
    #expect(suite.object(forKey: replacementKey) == nil)
    #expect((suite.persistentDomain(forName: name) ?? [:]).isEmpty)
    #expect(suite.string(forKey: registeredKey) == "default")
  }
}

@Suite("InMemoryUserDefaults")
struct InMemoryUserDefaultsTests {
  @Test func instancesDoNotShareData() throws {
    let name = "shared-\(UUID().uuidString)"
    let first = try #require(InMemoryUserDefaults(suiteName: name))
    let second = try #require(InMemoryUserDefaults(suiteName: name))

    first.set("first", forKey: "key")
    first.register(defaults: ["registered": "first"])

    #expect(second.object(forKey: "key") == nil)
    #expect(second.object(forKey: "registered") == nil)
    #expect(second.persistentDomain(forName: name) == nil)

    second.set("second", forKey: "key")
    #expect(first.string(forKey: "key") == "first")
    #expect(second.string(forKey: "key") == "second")
  }

  @Test func defaultsPublisherDeliversChange() {
    let suite = TestDefaults.makeSuite()
    let key = Defaults.Key<Int>("publisher-\(UUID().uuidString)", default: 0, suite: suite)
    var received: [Int] = []
    let cancellable = Defaults.publisher(key, options: []).sink { received.append($0.newValue) }
    defer { cancellable.cancel() }

    Defaults[key] = 7
    #expect(received == [7])

    key.reset()
    #expect(received == [7, 0])
  }

  @Test func writeFromAnotherThreadWaitsForNotification() throws {
    let key = "k"
    let suite = try #require(InMemoryUserDefaults(suiteName: "notification-\(UUID().uuidString)"))
    let recorder = WriteNotificationRecorder(suite: suite, key: key)
    suite.addObserver(recorder, forKeyPath: key, options: [.old, .new], context: nil)
    defer { suite.removeObserver(recorder, forKeyPath: key) }

    suite.set(1, forKey: key)

    #expect(recorder.backgroundWriteFinished.wait(timeout: .now() + 60) == .success)
    #expect(recorder.waitTimedOut)
    #expect(recorder.newValues == [1, 2])
    #expect(suite.integer(forKey: key) == 2)
  }

  @Test func concurrentWritesFromManyTasksLoseNothing() async throws {
    let created = try #require(InMemoryUserDefaults(suiteName: "concurrent-\(UUID().uuidString)"))
    // InMemoryUserDefaults guards its data with a lock.
    nonisolated(unsafe) let suite = created
    let count = 200

    await withTaskGroup(of: Void.self) { group in
      for index in 0..<count {
        group.addTask {
          suite.set(index, forKey: "key-\(index)")
        }
      }
    }

    let domain = try #require(suite.persistentDomain(forName: suite.suiteName))
    #expect(domain.count == count)
    for index in 0..<count {
      #expect(suite.integer(forKey: "key-\(index)") == index)
    }
  }
}

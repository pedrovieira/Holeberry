import Foundation

/// In-memory `UserDefaults` stand-in for tests. All values and registered
/// defaults live in guarded dictionaries, so reads and writes never reach the
/// preferences system.
///
/// Apple's `NSUserDefaults.h` says "Don't subclass `UserDefaults`." This type is
/// a deliberate exception, for tests only: on loaded CI Macs, real suites
/// sometimes returned the previous value after a write. The contract tests
/// compare it with a real suite, so a system change shows up as a failure.
/// Never use it in app code.
///
/// Known differences from a real suite: it posts no
/// `UserDefaults.didChangeNotification`; `removePersistentDomain` and
/// `setPersistentDomain` notify observers once per changed key; registered
/// defaults belong to one instance; and the global and argument domains are
/// not searched.
open class InMemoryUserDefaults: UserDefaults {
  public let suiteName: String
  private let lock = NSLock()
  // Recursive because an observer may write from its callback.
  private let writeLock = NSRecursiveLock()
  private var values: [String: Any] = [:]
  private var registeredValues: [String: Any] = [:]
  private var hasPersistentDomain = false

  public override init?(suiteName suitename: String?) {
    let name: String
    if let suitename {
      guard !suitename.isEmpty else { return nil }
      name = suitename
    } else {
      name = "com.holeberry.inmemory.\(UUID().uuidString)"
    }
    self.suiteName = name
    super.init(suiteName: name)
  }

  open override func object(forKey defaultName: String) -> Any? {
    lock.withLock {
      values[defaultName] ?? registeredValues[defaultName]
    }
  }

  open override func set(_ value: Any?, forKey defaultName: String) {
    update(value, forKey: defaultName)
  }

  open override func removeObject(forKey defaultName: String) {
    update(nil, forKey: defaultName)
  }

  open override func set(_ value: Int, forKey defaultName: String) {
    set(NSNumber(value: value), forKey: defaultName)
  }

  open override func set(_ value: Float, forKey defaultName: String) {
    set(NSNumber(value: value), forKey: defaultName)
  }

  open override func set(_ value: Double, forKey defaultName: String) {
    set(NSNumber(value: value), forKey: defaultName)
  }

  open override func set(_ value: Bool, forKey defaultName: String) {
    set(NSNumber(value: value), forKey: defaultName)
  }

  open override func set(_ value: URL?, forKey defaultName: String) {
    guard let value else {
      removeObject(forKey: defaultName)
      return
    }
    if let data = try? NSKeyedArchiver.archivedData(
      withRootObject: value,
      requiringSecureCoding: false
    ) {
      set(data, forKey: defaultName)
    } else {
      set(value, forKey: defaultName)
    }
  }

  open override func string(forKey defaultName: String) -> String? {
    let value = object(forKey: defaultName)
    if let string = value as? String { return string }
    return (value as? NSNumber)?.stringValue
  }

  open override func array(forKey defaultName: String) -> [Any]? {
    object(forKey: defaultName) as? [Any]
  }

  open override func dictionary(forKey defaultName: String) -> [String: Any]? {
    object(forKey: defaultName) as? [String: Any]
  }

  open override func data(forKey defaultName: String) -> Data? {
    object(forKey: defaultName) as? Data
  }

  open override func stringArray(forKey defaultName: String) -> [String]? {
    object(forKey: defaultName) as? [String]
  }

  open override func integer(forKey defaultName: String) -> Int {
    let value = object(forKey: defaultName)
    if let number = value as? NSNumber { return number.intValue }
    if let string = value as? String { return Int(string) ?? 0 }
    return 0
  }

  open override func float(forKey defaultName: String) -> Float {
    let value = object(forKey: defaultName)
    if let number = value as? NSNumber { return number.floatValue }
    if let string = value as? String { return (string as NSString).floatValue }
    return 0
  }

  open override func double(forKey defaultName: String) -> Double {
    let value = object(forKey: defaultName)
    if let number = value as? NSNumber { return number.doubleValue }
    if let string = value as? String { return (string as NSString).doubleValue }
    return 0
  }

  open override func bool(forKey defaultName: String) -> Bool {
    let value = object(forKey: defaultName)
    if let number = value as? NSNumber { return number.boolValue }
    if let string = value as? String {
      return ["YES", "true", "1"].contains { string.caseInsensitiveCompare($0) == .orderedSame }
    }
    return false
  }

  open override func url(forKey defaultName: String) -> URL? {
    let value = object(forKey: defaultName)
    if let url = value as? URL { return url }
    if let string = value as? String { return URL(fileURLWithPath: string) }
    if let data = value as? Data,
      let nsURL = try? NSKeyedUnarchiver.unarchivedObject(ofClass: NSURL.self, from: data)
    {
      return nsURL as URL
    }
    return nil
  }

  open override func register(defaults registrationDictionary: [String: Any]) {
    lock.withLock {
      for (key, value) in registrationDictionary {
        registeredValues[key] = value
      }
    }
  }

  open override func persistentDomain(forName domainName: String) -> [String: Any]? {
    guard domainName == suiteName else { return nil }
    return lock.withLock {
      guard hasPersistentDomain else { return nil }
      return values
    }
  }

  open override func setPersistentDomain(_ domain: [String: Any], forName defaultName: String) {
    guard defaultName == suiteName else { return }
    let oldKeys = lock.withLock { () -> [String] in
      hasPersistentDomain = true
      return Array(values.keys)
    }
    for key in oldKeys where domain[key] == nil {
      removeObject(forKey: key)
    }
    for (key, value) in domain {
      set(value, forKey: key)
    }
  }

  open override func removePersistentDomain(forName defaultName: String) {
    guard defaultName == suiteName else { return }
    let oldKeys = lock.withLock { () -> [String] in
      guard hasPersistentDomain || !values.isEmpty else { return [] }
      hasPersistentDomain = true
      return Array(values.keys)
    }
    for key in oldKeys {
      removeObject(forKey: key)
    }
  }

  open override func dictionaryRepresentation() -> [String: Any] {
    lock.withLock {
      registeredValues.merging(values) { _, setValue in setValue }
    }
  }

  open override func synchronize() -> Bool {
    true
  }

  private func update(_ newValue: Any?, forKey key: String) {
    if let newValue {
      precondition(
        PropertyListSerialization.propertyList(newValue, isValidFor: .binary),
        "InMemoryUserDefaults cannot store a non-property-list value for key '\(key)'"
      )
    }
    writeLock.withLock {
      let (oldVisible, newVisible) = lock.withLock {
        (
          values[key] ?? registeredValues[key],
          newValue ?? registeredValues[key]
        )
      }
      let changed = !Self.valuesEqual(oldVisible, newVisible)
      if changed {
        willChangeValue(forKey: key)
      }
      lock.withLock {
        if let newValue {
          values[key] = newValue
          hasPersistentDomain = true
        } else if values.removeValue(forKey: key) != nil {
          hasPersistentDomain = true
        }
      }
      if changed {
        didChangeValue(forKey: key)
      }
    }
  }

  private static func valuesEqual(_ lhs: Any?, _ rhs: Any?) -> Bool {
    switch (lhs, rhs) {
    case (nil, nil):
      return true
    case (let lhs?, let rhs?):
      return CFEqual(lhs as CFTypeRef, rhs as CFTypeRef)
    default:
      return false
    }
  }
}

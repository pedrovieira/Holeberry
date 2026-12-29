import Foundation
import HoleberryCore

/// Configurable mock implementing `KeychainDataStoring` for unit tests.
public final class MockKeychainDataStore: KeychainDataStoring, @unchecked Sendable {
  public var storedData: [String: Data] = [:]
  public var errorStub: (any Error)?
  public var readErrorStub: (any Error)?
  public var saveErrorStub: (any Error)?
  public private(set) var readCallCount = 0
  public private(set) var saveCallCount = 0
  public private(set) var lastReadKey: String?
  public private(set) var lastSavedData: (data: Data, key: String)?

  public init() {}

  public func readData(forKey key: String) throws -> Data? {
    readCallCount += 1
    lastReadKey = key
    if let readErrorStub { throw readErrorStub }
    if let errorStub { throw errorStub }
    return storedData[key]
  }

  public func saveData(_ data: Data, forKey key: String) throws {
    saveCallCount += 1
    lastSavedData = (data, key)
    if let saveErrorStub { throw saveErrorStub }
    if let errorStub { throw errorStub }
    storedData[key] = data
  }
}

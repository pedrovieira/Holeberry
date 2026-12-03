import HoleberryCore

@MainActor
public final class StubSharedStorage: SharedStorageProviding {
  public let locationValue: SharedStorageLocation
  public let keychainValue: any KeychainManaging
  public var locationError: (any Error)?
  public var keychainError: (any Error)?
  public private(set) var keychainCallCount = 0

  public init(location: SharedStorageLocation, keychain: any KeychainManaging) {
    locationValue = location
    keychainValue = keychain
  }

  public func location() throws -> SharedStorageLocation {
    if let locationError { throw locationError }
    return locationValue
  }

  public func keychain() throws -> any KeychainManaging {
    keychainCallCount += 1
    if let keychainError { throw keychainError }
    return keychainValue
  }
}

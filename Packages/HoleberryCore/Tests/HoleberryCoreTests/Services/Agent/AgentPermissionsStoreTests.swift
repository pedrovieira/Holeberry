import Combine
import Foundation
import HoleberryCoreTestSupport
import Testing

@testable import HoleberryCore

private struct StoreTestError: Error, Equatable {}

private let customPermissions = AgentPermissions(
  isEnabled: true,
  level: .readAndWrite
)

@MainActor
@Suite("Agent permissions store")
struct AgentPermissionsStoreTests {
  @Test("Missing item gives default permissions with access off")
  func missingItemGivesDefault() {
    let keychain = MockKeychainDataStore()
    let store = KeychainAgentPermissionsStore(keychain: keychain)

    #expect(store.permissions == .defaultValue)
    #expect(!store.permissions.isEnabled)
    #expect(keychain.readCallCount == 1)
    #expect(keychain.lastReadKey == "agentPermissions")
    #expect(keychain.saveCallCount == 0)
  }

  @Test("Saved permissions load in a new store")
  func savedPermissionsLoadInNewStore() throws {
    let keychain = MockKeychainDataStore()
    let first = KeychainAgentPermissionsStore(keychain: keychain)

    try first.save(customPermissions)

    let second = KeychainAgentPermissionsStore(keychain: keychain)
    #expect(second.permissions == customPermissions)
    #expect(keychain.saveCallCount == 1)
    #expect(keychain.storedData.count == 1)
    #expect(keychain.storedData["agentPermissions"] != nil)
  }

  @Test("Saved data in the old shape gives default permissions with access off")
  func oldShapeDataGivesDefault() {
    let keychain = MockKeychainDataStore()
    keychain.storedData["agentPermissions"] = Data(
      #"{"isEnabled":true,"allowsBlockingChanges":true,"allowsDomainUnblocks":true,"allowsGravityUpdates":true}"#.utf8
    )

    let store = KeychainAgentPermissionsStore(keychain: keychain)

    #expect(store.permissions == .defaultValue)
    #expect(!store.permissions.isEnabled)
    #expect(store.permissions.level == .readOnly)
  }

  @Test("Corrupt data gives default permissions with access off")
  func corruptDataGivesDefault() {
    let keychain = MockKeychainDataStore()
    keychain.storedData["agentPermissions"] = Data("not-json".utf8)

    let store = KeychainAgentPermissionsStore(keychain: keychain)

    #expect(store.permissions == .defaultValue)
    #expect(!store.permissions.isEnabled)
  }

  @Test("Read error gives default permissions with access off")
  func readErrorGivesDefault() {
    let keychain = MockKeychainDataStore()
    keychain.readErrorStub = StoreTestError()

    let store = KeychainAgentPermissionsStore(keychain: keychain)

    #expect(store.permissions == .defaultValue)
    #expect(!store.permissions.isEnabled)
    #expect(keychain.readCallCount == 1)
  }

  @Test("A failed save throws, keeps the old value and publishes nothing")
  func failedSaveKeepsOldValue() throws {
    let keychain = MockKeychainDataStore()
    let storedData = try TestJSON.encoder.encode(customPermissions)
    keychain.storedData["agentPermissions"] = storedData
    let store = KeychainAgentPermissionsStore(keychain: keychain)
    var received: [AgentPermissions] = []
    let cancellable = store.permissionsPublisher.sink { received.append($0) }
    defer { cancellable.cancel() }
    keychain.saveErrorStub = StoreTestError()

    #expect(throws: StoreTestError.self) {
      try store.save(.defaultValue)
    }

    #expect(store.permissions == customPermissions)
    #expect(received == [customPermissions])
    #expect(keychain.storedData["agentPermissions"] == storedData)
  }

  @Test("A successful save publishes the new value")
  func successfulSavePublishesNewValue() throws {
    let keychain = MockKeychainDataStore()
    let store = KeychainAgentPermissionsStore(keychain: keychain)
    let original = store.permissions
    var received: [AgentPermissions] = []
    let cancellable = store.permissionsPublisher.sink { received.append($0) }
    defer { cancellable.cancel() }

    try store.save(customPermissions)

    #expect(store.permissions == customPermissions)
    #expect(received == [original, customPermissions])
    #expect(keychain.saveCallCount == 1)
  }

  @Test("Shared Keychain factory selects a data protection shared service")
  func sharedKeychainConfiguration() throws {
    let bundleURL = try TestBundles.makeAppBundle(identifier: "me.example.host")
    defer { TestBundles.remove(bundleURL) }
    let bundle = try TestBundles.bundle(at: bundleURL)

    let keychain = try KeychainManager.shared(
      accessGroup: "TEAMID.me.example.tests.shared",
      interactive: true,
      startingAt: bundle
    )

    #expect(keychain.service == "me.example.host.shared")
    #expect(keychain.accessGroup == "TEAMID.me.example.tests.shared")
    #expect(keychain.usesDataProtectionKeychain)
    #expect(keychain.isInteractive)
  }
}

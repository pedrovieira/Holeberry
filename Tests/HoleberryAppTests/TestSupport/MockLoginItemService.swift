import Foundation

/// Configurable mock implementing `LoginItemServicing` for unit tests.
final class MockLoginItemService: LoginItemServicing {
  /// Current status returned by `status`.
  var statusStub: LoginItemStatus = .notRegistered
  var registerStub: Result<Void, any Error> = .success(())
  var unregisterStub: Result<Void, any Error> = .success(())
  /// Optional status applied after `register()` finishes.
  var statusAfterRegister: LoginItemStatus?
  /// Optional status applied after `unregister()` finishes.
  var statusAfterUnregister: LoginItemStatus?
  private(set) var registerCallCount = 0
  private(set) var unregisterCallCount = 0
  private(set) var openLoginItemsSettingsCallCount = 0

  init() {}

  var status: LoginItemStatus {
    statusStub
  }

  func register() throws {
    registerCallCount += 1
    defer {
      if let statusAfterRegister {
        statusStub = statusAfterRegister
      }
    }
    try registerStub.get()
  }

  func unregister() throws {
    unregisterCallCount += 1
    defer {
      if let statusAfterUnregister {
        statusStub = statusAfterUnregister
      }
    }
    try unregisterStub.get()
  }

  func openLoginItemsSettings() {
    openLoginItemsSettingsCallCount += 1
  }
}

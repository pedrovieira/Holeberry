import ServiceManagement
import Testing

private enum LoginItemTestError: Error, Equatable {
  case registerFailed
  case unregisterFailed
}

@Suite("LaunchAtLoginRules")
struct LaunchAtLoginRulesTests {
  @Test func onlyEnabledStatusIsOn() {
    #expect(LaunchAtLoginRules.isOn(for: .enabled))
    #expect(!LaunchAtLoginRules.isOn(for: .requiresApproval))
    #expect(!LaunchAtLoginRules.isOn(for: .notRegistered))
    #expect(!LaunchAtLoginRules.isOn(for: .notFound))
  }

  @Test func turnOnShowsOnWhenEnabled() {
    let service = MockLoginItemService()
    service.statusStub = .notRegistered
    service.statusAfterRegister = .enabled
    service.registerStub = .success(())
    let result = LaunchAtLoginRules.toggle(on: true, service: service)
    #expect(service.status == .enabled)
    #expect(result.isOn)
    #expect(result.error == nil)
    #expect(service.registerCallCount == 1)
    #expect(service.unregisterCallCount == 0)
    #expect(service.openLoginItemsSettingsCallCount == 0)
  }

  @Test func turnOnOpensSettingsWhenBlocked() {
    let service = MockLoginItemService()
    service.statusStub = .notRegistered
    service.statusAfterRegister = .requiresApproval
    service.registerStub = .success(())
    let result = LaunchAtLoginRules.toggle(on: true, service: service)
    #expect(service.status == .requiresApproval)
    #expect(!result.isOn)
    #expect(result.error == nil)
    #expect(service.registerCallCount == 1)
    #expect(service.unregisterCallCount == 0)
    #expect(service.openLoginItemsSettingsCallCount == 1)
  }

  @Test func turnOnOpensSettingsWhenBlockedAndRegisterFails() {
    let service = MockLoginItemService()
    service.statusStub = .notRegistered
    service.statusAfterRegister = .requiresApproval
    service.registerStub = .failure(LoginItemTestError.registerFailed)
    let result = LaunchAtLoginRules.toggle(on: true, service: service)
    #expect(service.status == .requiresApproval)
    #expect(!result.isOn)
    #expect(result.error as? LoginItemTestError == .registerFailed)
    #expect(service.registerCallCount == 1)
    #expect(service.unregisterCallCount == 0)
    #expect(service.openLoginItemsSettingsCallCount == 1)
  }

  @Test func turnOnAgainWhileBlockedOpensSettingsAgain() {
    let service = MockLoginItemService()
    service.statusStub = .notRegistered
    service.statusAfterRegister = .requiresApproval
    service.registerStub = .success(())
    let first = LaunchAtLoginRules.toggle(on: true, service: service)
    let second = LaunchAtLoginRules.toggle(on: true, service: service)
    #expect(service.status == .requiresApproval)
    #expect(!first.isOn)
    #expect(first.error == nil)
    #expect(!second.isOn)
    #expect(second.error == nil)
    #expect(service.registerCallCount == 2)
    #expect(service.unregisterCallCount == 0)
    #expect(service.openLoginItemsSettingsCallCount == 2)
  }

  @Test func turnOnStaysOnWhenRegisterFailsButItemIsEnabled() {
    let service = MockLoginItemService()
    service.statusStub = .enabled
    service.statusAfterRegister = .enabled
    service.registerStub = .failure(LoginItemTestError.registerFailed)
    let result = LaunchAtLoginRules.toggle(on: true, service: service)
    #expect(service.status == .enabled)
    #expect(result.isOn)
    #expect(result.error as? LoginItemTestError == .registerFailed)
    #expect(service.registerCallCount == 1)
    #expect(service.unregisterCallCount == 0)
    #expect(service.openLoginItemsSettingsCallCount == 0)
  }

  @Test func turnOnShowsOffWhenRegisterFails() {
    let service = MockLoginItemService()
    service.statusStub = .notRegistered
    service.statusAfterRegister = .notRegistered
    service.registerStub = .failure(LoginItemTestError.registerFailed)
    let result = LaunchAtLoginRules.toggle(on: true, service: service)
    #expect(service.status == .notRegistered)
    #expect(!result.isOn)
    #expect(result.error as? LoginItemTestError == .registerFailed)
    #expect(service.registerCallCount == 1)
    #expect(service.unregisterCallCount == 0)
    #expect(service.openLoginItemsSettingsCallCount == 0)
  }

  @Test func turnOnShowsOffWhenItemIsNotFound() {
    let service = MockLoginItemService()
    service.statusStub = .notRegistered
    service.statusAfterRegister = .notFound
    service.registerStub = .success(())
    let result = LaunchAtLoginRules.toggle(on: true, service: service)
    #expect(service.status == .notFound)
    #expect(!result.isOn)
    #expect(result.error == nil)
    #expect(service.registerCallCount == 1)
    #expect(service.unregisterCallCount == 0)
    #expect(service.openLoginItemsSettingsCallCount == 0)
  }

  @Test func turnOffRemovesItem() {
    let service = MockLoginItemService()
    service.statusStub = .enabled
    service.statusAfterUnregister = .notRegistered
    service.unregisterStub = .success(())
    let result = LaunchAtLoginRules.toggle(on: false, service: service)
    #expect(service.status == .notRegistered)
    #expect(!result.isOn)
    #expect(result.error == nil)
    #expect(service.registerCallCount == 0)
    #expect(service.unregisterCallCount == 1)
    #expect(service.openLoginItemsSettingsCallCount == 0)
  }

  @Test func turnOffWhileBlockedDoesNotOpenSettings() {
    let service = MockLoginItemService()
    service.statusStub = .requiresApproval
    service.statusAfterUnregister = .requiresApproval
    service.unregisterStub = .success(())
    let result = LaunchAtLoginRules.toggle(on: false, service: service)
    #expect(service.status == .requiresApproval)
    #expect(!result.isOn)
    #expect(result.error == nil)
    #expect(service.registerCallCount == 0)
    #expect(service.unregisterCallCount == 1)
    #expect(service.openLoginItemsSettingsCallCount == 0)
  }

  @Test func turnOffStaysOnWhenUnregisterFails() {
    let service = MockLoginItemService()
    service.statusStub = .enabled
    service.statusAfterUnregister = .enabled
    service.unregisterStub = .failure(LoginItemTestError.unregisterFailed)
    let result = LaunchAtLoginRules.toggle(on: false, service: service)
    #expect(service.status == .enabled)
    #expect(result.isOn)
    #expect(result.error as? LoginItemTestError == .unregisterFailed)
    #expect(service.registerCallCount == 0)
    #expect(service.unregisterCallCount == 1)
    #expect(service.openLoginItemsSettingsCallCount == 0)
  }
}

@Suite("LiveLoginItemService")
struct LiveLoginItemServiceTests {
  @Test func mapsEachKnownStatus() {
    #expect(LiveLoginItemService.loginItemStatus(.notRegistered) == .notRegistered)
    #expect(LiveLoginItemService.loginItemStatus(.enabled) == .enabled)
    #expect(LiveLoginItemService.loginItemStatus(.requiresApproval) == .requiresApproval)
    #expect(LiveLoginItemService.loginItemStatus(.notFound) == .notFound)
  }
}

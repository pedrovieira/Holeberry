import ServiceManagement
import Testing

private enum LoginItemTestError: Error, Equatable {
  case registerFailed
  case unregisterFailed
}

@Suite("LaunchAtLoginRules")
struct LaunchAtLoginRulesTests {
  @Test func syncMapsEachStatus() {
    #expect(LaunchAtLoginRules.sync(status: .enabled) == LaunchAtLoginState(isOn: true, requiresApproval: false))
    #expect(
      LaunchAtLoginRules.sync(status: .requiresApproval) == LaunchAtLoginState(isOn: false, requiresApproval: true)
    )
    #expect(LaunchAtLoginRules.sync(status: .notRegistered) == LaunchAtLoginState(isOn: false, requiresApproval: false))
    #expect(LaunchAtLoginRules.sync(status: .notFound) == LaunchAtLoginState(isOn: false, requiresApproval: false))
  }

  @Test func toggleOnRegistersAndReadsStatusAfterRegistering() {
    let service = MockLoginItemService()
    service.statusStub = .notRegistered
    service.statusAfterRegister = .enabled
    service.registerStub = .success(())
    let result = LaunchAtLoginRules.toggle(on: true, service: service)
    #expect(result.state == LaunchAtLoginState(isOn: true, requiresApproval: false))
    #expect(result.error == nil)
    #expect(service.registerCallCount == 1)
    #expect(service.unregisterCallCount == 0)
  }

  @Test func toggleOnKeepsOnWhenStatusRequiresApproval() {
    let service = MockLoginItemService()
    service.statusStub = .notRegistered
    service.statusAfterRegister = .requiresApproval
    service.registerStub = .success(())
    let result = LaunchAtLoginRules.toggle(on: true, service: service)
    #expect(result.state == LaunchAtLoginState(isOn: true, requiresApproval: true))
    #expect(result.error == nil)
    #expect(service.registerCallCount == 1)
    #expect(service.unregisterCallCount == 0)
  }

  @Test func toggleOffUnregistersAndReadsApprovalFromStatus() {
    let service = MockLoginItemService()
    service.statusStub = .notRegistered
    service.statusAfterUnregister = .requiresApproval
    service.unregisterStub = .success(())
    let result = LaunchAtLoginRules.toggle(on: false, service: service)
    #expect(result.state == LaunchAtLoginState(isOn: false, requiresApproval: true))
    #expect(result.error == nil)
    #expect(service.unregisterCallCount == 1)
    #expect(service.registerCallCount == 0)
  }

  @Test func registerFailureRollsToggleBackOffAndReadsApproval() {
    let service = MockLoginItemService()
    service.statusStub = .notRegistered
    service.statusAfterRegister = .requiresApproval
    service.registerStub = .failure(LoginItemTestError.registerFailed)
    let result = LaunchAtLoginRules.toggle(on: true, service: service)
    #expect(result.state == LaunchAtLoginState(isOn: false, requiresApproval: true))
    #expect(result.error as? LoginItemTestError == .registerFailed)
    #expect(service.registerCallCount == 1)
    #expect(service.unregisterCallCount == 0)
  }

  @Test func unregisterFailureRollsToggleBackOnWithoutLoginItem() {
    let service = MockLoginItemService()
    service.statusStub = .notRegistered
    service.statusAfterUnregister = .requiresApproval
    service.unregisterStub = .failure(LoginItemTestError.unregisterFailed)
    let result = LaunchAtLoginRules.toggle(on: false, service: service)
    #expect(result.state == LaunchAtLoginState(isOn: true, requiresApproval: true))
    #expect(result.error as? LoginItemTestError == .unregisterFailed)
    #expect(service.unregisterCallCount == 1)
    #expect(service.registerCallCount == 0)
  }
}

@Suite("SMAppService login item service")
struct SMAppServiceLoginItemServiceTests {
  @Test func mapsEachKnownStatus() {
    #expect(SMAppServiceLoginItemService.loginItemStatus(.notRegistered) == .notRegistered)
    #expect(SMAppServiceLoginItemService.loginItemStatus(.enabled) == .enabled)
    #expect(SMAppServiceLoginItemService.loginItemStatus(.requiresApproval) == .requiresApproval)
    #expect(SMAppServiceLoginItemService.loginItemStatus(.notFound) == .notFound)
  }
}

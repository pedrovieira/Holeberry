import Defaults
import Foundation
import HoleberryCoreTestSupport
import Testing

@testable import HoleberryCore

private func makePermissions(
  isEnabled: Bool = true,
  level: AgentAccessLevel = .readAndControl,
  allowsBlockingChanges: Bool = true,
  allowsDomainUnblocks: Bool = true,
  allowsGravityUpdates: Bool = true
) -> AgentPermissions {
  AgentPermissions(
    isEnabled: isEnabled,
    level: level,
    allowsBlockingChanges: allowsBlockingChanges,
    allowsDomainUnblocks: allowsDomainUnblocks,
    allowsGravityUpdates: allowsGravityUpdates
  )
}

@Suite("Agent permissions")
struct AgentPermissionsTests {
  private let readCommands: [AgentCommand] = [
    .servers, .status, .stats, .blocked(limit: 20), .clients
  ]
  private let actionCommands: [AgentCommand] = [
    .pause(seconds: 60), .resume, .unblock(domain: "example.com", seconds: 60), .updateGravity
  ]

  @Test("An empty suite is off and read only")
  func emptySuiteDefaults() {
    let suite = TestDefaults.makeSuite()

    let permissions = AgentPermissions.current(suite: suite)

    #expect(!permissions.isEnabled)
    #expect(permissions.level == .readOnly)
    #expect(permissions.allowsBlockingChanges)
    #expect(permissions.allowsDomainUnblocks)
    #expect(permissions.allowsGravityUpdates)
  }

  @Test("current reads every saved setting")
  func currentReadsSavedSettings() {
    let suite = TestDefaults.makeSuite()
    Defaults[.agentAccessEnabled(suite: suite)] = true
    Defaults[.agentAccessLevel(suite: suite)] = .readAndControl
    Defaults[.agentAllowsBlockingChanges(suite: suite)] = false
    Defaults[.agentAllowsDomainUnblocks(suite: suite)] = false
    Defaults[.agentAllowsGravityUpdates(suite: suite)] = false

    let permissions = AgentPermissions.current(suite: suite)

    #expect(
      permissions
        == AgentPermissions(
          isEnabled: true,
          level: .readAndControl,
          allowsBlockingChanges: false,
          allowsDomainUnblocks: false,
          allowsGravityUpdates: false
        )
    )
  }

  @Test("Access off denies every command")
  func accessOffDeniesAllCommands() {
    let permissions = makePermissions(isEnabled: false)

    for command in readCommands + actionCommands {
      let error = permissions.denial(for: command)
      #expect(error?.code == .accessOff)
      #expect(error?.message == "Agent access is off. Turn it on in Holeberry Settings > AI.")
    }
  }

  @Test("Read only allows the five reads and denies the four actions")
  func readOnlyAllowsReadsAndDeniesActions() {
    let permissions = makePermissions(level: .readOnly)

    for command in readCommands {
      #expect(permissions.denial(for: command) == nil)
    }
    for command in actionCommands {
      let error = permissions.denial(for: command)
      #expect(error?.code == .actionNotAllowed)
      #expect(error?.message == "This action is not allowed. Change it in Holeberry Settings > AI.")
    }
  }

  @Test("Read and control allows every command when all switches are on")
  func readAndControlAllowsAllWhenSwitchesOn() {
    let permissions = makePermissions()

    for command in readCommands + actionCommands {
      #expect(permissions.denial(for: command) == nil)
    }
  }

  @Test("A blocking changes switch off denies pause and resume only")
  func blockingSwitchDeniesBlockingCommands() {
    let permissions = makePermissions(allowsBlockingChanges: false)

    #expect(permissions.denial(for: .pause(seconds: 60))?.code == .actionNotAllowed)
    #expect(permissions.denial(for: .resume)?.code == .actionNotAllowed)
    #expect(permissions.denial(for: .unblock(domain: "example.com", seconds: 60)) == nil)
    #expect(permissions.denial(for: .updateGravity) == nil)
    for command in readCommands {
      #expect(permissions.denial(for: command) == nil)
    }
  }

  @Test("A domain unblocks switch off denies unblock only")
  func unblockSwitchDeniesUnblock() {
    let permissions = makePermissions(allowsDomainUnblocks: false)

    #expect(permissions.denial(for: .unblock(domain: "example.com", seconds: 60))?.code == .actionNotAllowed)
    #expect(permissions.denial(for: .pause(seconds: 60)) == nil)
    #expect(permissions.denial(for: .resume) == nil)
    #expect(permissions.denial(for: .updateGravity) == nil)
    for command in readCommands {
      #expect(permissions.denial(for: command) == nil)
    }
  }

  @Test("A gravity updates switch off denies updateGravity only")
  func gravitySwitchDeniesGravity() {
    let permissions = makePermissions(allowsGravityUpdates: false)

    #expect(permissions.denial(for: .updateGravity)?.code == .actionNotAllowed)
    #expect(permissions.denial(for: .pause(seconds: 60)) == nil)
    #expect(permissions.denial(for: .resume) == nil)
    #expect(permissions.denial(for: .unblock(domain: "example.com", seconds: 60)) == nil)
    for command in readCommands {
      #expect(permissions.denial(for: command) == nil)
    }
  }
}

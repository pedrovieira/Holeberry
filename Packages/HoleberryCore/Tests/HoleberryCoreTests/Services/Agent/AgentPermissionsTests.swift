import Foundation
import HoleberryCoreTestSupport
import Testing

@testable import HoleberryCore

private func makePermissions(
  isEnabled: Bool = true,
  level: AgentAccessLevel = .readAndWrite
) -> AgentPermissions {
  AgentPermissions(isEnabled: isEnabled, level: level)
}

@Suite("Agent permissions")
struct AgentPermissionsTests {
  private let readCommands: [AgentCommand] = [
    .servers, .status, .stats, .blocked(limit: 20), .clients
  ]
  private let actionCommands: [AgentCommand] = [
    .pause(seconds: 60), .resume, .unblock(domain: "example.com", seconds: 60), .updateGravity
  ]

  @Test("Default permissions are off and read only")
  func defaultValue() {
    let permissions = AgentPermissions.defaultValue
    #expect(!permissions.isEnabled)
    #expect(permissions.level == .readOnly)
  }

  @Test("Permissions round-trip through Codable")
  func codableRoundTrip() throws {
    let permissions = makePermissions(isEnabled: true, level: .readAndWrite)

    let data = try TestJSON.encoder.encode(permissions)
    let decoded = try TestJSON.decoder.decode(AgentPermissions.self, from: data)

    #expect(decoded == permissions)
    #expect(decoded.isEnabled)
    #expect(decoded.level == .readAndWrite)
  }

  @Test("Access off denies every command, also at read and write")
  func accessOffDeniesAllCommands() {
    for level in AgentAccessLevel.allCases {
      let permissions = makePermissions(isEnabled: false, level: level)

      for command in readCommands + actionCommands {
        let error = permissions.denial(for: command)
        #expect(error?.code == .accessOff)
        #expect(error?.message == "Agent access is off. Turn it on in Holeberry Settings > AI.")
      }
    }
  }

  @Test("Read only allows every read and denies every action")
  func readOnlyAllowsReadsOnly() {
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

  @Test("Turning access on from the default allows the reads and no action")
  func accessOnFromDefaultAllowsOnlyReads() {
    var permissions = AgentPermissions.defaultValue
    permissions.isEnabled = true
    for command in readCommands { #expect(permissions.denial(for: command) == nil) }
    for command in actionCommands {
      #expect(permissions.denial(for: command)?.code == .actionNotAllowed)
    }
  }

  @Test("Read and write allows every command")
  func readAndWriteAllowsAllCommands() {
    let permissions = makePermissions(level: .readAndWrite)
    for command in readCommands + actionCommands {
      #expect(permissions.denial(for: command) == nil)
    }
  }
}

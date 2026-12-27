import AppKit
import HoleberryCore
import HoleberryCoreTestSupport
import Testing

@MainActor
@Suite("Menu certificate issues")
struct MenuCertificateIssueTests {
  enum TrustCase: String, CaseIterable, Sendable {
    case unspecified
    case system

    var trust: ServerTrust? {
      switch self {
      case .unspecified: nil
      case .system: .system
      }
    }
  }

  enum NonIssueCase: String, CaseIterable, Sendable {
    case noState
    case healthy
    case authError
    case unreachable
    case rejectedInvalidURL

    var state: ServerConnectionState? {
      switch self {
      case .noState: nil
      case .healthy: .healthy
      case .authError: .authError(reason: .authenticationFailed)
      case .unreachable: .unreachable(lastSeen: nil)
      case .rejectedInvalidURL: .certificateRejected(lastSeen: nil)
      }
    }

    var url: String {
      self == .rejectedInvalidURL ? "not a url" : "https://pi.local"
    }
  }

  @Test(
    "An HTTPS rejection without a pin shows Certificate Not Trusted",
    arguments: TrustCase.allCases
  )
  func httpsRejectionWithoutPinShowsCertificateNotTrusted(testCase: TrustCase) throws {
    var fixture = MenuFixture()
    fixture.servers = [
      ServerConfig(
        id: MenuFixture.homeID,
        label: "Home",
        url: "https://pi.local",
        version: .v6,
        trust: testCase.trust
      )
    ]
    fixture.connectionStates = [MenuFixture.homeID: .certificateRejected(lastSeen: nil)]
    let menu = fixture.buildMenu()
    let item = try #require(menu.items.first { $0.title == "Certificate Not Trusted — Open Settings…" })

    #expect(item.isEnabled)
    #expect(
      MenuRenderer.renderRow(item)
        == "Certificate Not Trusted — Open Settings…  action=openAppSettings:  img"
    )
    #expect(
      instanceRows(in: menu) == [
        "INSTANCES  disabled",
        "◉ Home  disabled",
        "Certificate Not Trusted — Open Settings…  action=openAppSettings:  img"
      ]
    )
  }

  @Test("An untrusted redirect names the redirect host in the menu bar")
  func untrustedRedirectMenuBar() throws {
    var fixture = MenuFixture()
    fixture.servers = [
      ServerConfig(
        id: MenuFixture.homeID,
        label: "Home",
        url: "https://pi.local",
        version: .v6,
        trust: .pinned(sha256: "AB")
      )
    ]
    fixture.connectionStates = [
      MenuFixture.homeID: .certificateRejected(lastSeen: nil, host: "proxy.home")
    ]
    let menu = fixture.buildMenu()
    let item = try #require(menu.items.first { $0.title == "Untrusted Redirect — Open Settings…" })

    #expect(item.isEnabled)
    #expect(item.image?.accessibilityDescription == "Untrusted redirect to proxy.home")
    #expect(
      MenuRenderer.renderRow(item)
        == "Untrusted Redirect — Open Settings…  action=openAppSettings:  img"
    )
  }

  @Test(
    "Non-certificate states leave only the instance row",
    arguments: NonIssueCase.allCases
  )
  func nonCertificateStatesLeaveOnlyInstanceRow(testCase: NonIssueCase) throws {
    var fixture = MenuFixture()
    fixture.servers = [
      ServerConfig(id: MenuFixture.homeID, label: "Home", url: testCase.url, version: .v6)
    ]
    if let state = testCase.state {
      fixture.connectionStates = [MenuFixture.homeID: state]
    }
    let menu = fixture.buildMenu()
    let lines = MenuRenderer.render(menu).components(separatedBy: "\n")
    let instanceIndex = try #require(lines.firstIndex(of: "◉ Home  disabled"))
    try #require(lines.indices.contains(instanceIndex + 1))

    #expect(instanceRows(in: menu) == ["INSTANCES  disabled", "◉ Home  disabled"])
    #expect(lines[instanceIndex + 1] == "---")
  }

  private func instanceRows(in menu: NSMenu) -> [String] {
    let lines = MenuRenderer.render(menu).components(separatedBy: "\n")
    guard let start = lines.firstIndex(of: "INSTANCES  disabled") else { return [] }
    var rows = [lines[start]]
    for line in lines[(start + 1)...] {
      if line == "---" { break }
      rows.append(line)
    }
    return rows
  }
}

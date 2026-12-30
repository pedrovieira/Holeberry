import Foundation
import HoleberryCoreTestSupport
import Testing

@testable import HoleberryCore

private let v5BaseURL = URL(string: "http://192.168.1.100")!

@Suite("ServerCapabilities")
struct ServerCapabilitiesTests {
  @Test("v5 capabilities")
  func capabilitiesForV5() {
    let server = ServerConfig(url: "http://192.168.1.100", version: .v5)
    let capabilities = server.capabilities
    #expect(
      capabilities.blocklistRefresh
        == .unavailable(reason: PiholeV5Service.blocklistRefreshUnsupportedReason)
    )
    #expect(!capabilities.blocklistRefresh.isAvailable)
    #expect(capabilities.kindLabel == "v5")
    #expect(server.typeName == "Pi-hole v5")
    #expect(capabilities == PiholeV5Service.capabilities)
    #expect(
      PiholeV5Service.blocklistRefreshUnsupportedReason
        == "Gravity updates via API are not supported by Pi-hole v5")
  }

  @Test("v6 capabilities")
  func capabilitiesForV6() {
    let server = ServerConfig(url: "http://192.168.1.100", version: .v6)
    let capabilities = server.capabilities
    #expect(capabilities.blocklistRefresh == .available)
    #expect(capabilities.blocklistRefresh.isAvailable)
    #expect(capabilities.kindLabel == "v6")
    #expect(server.typeName == "Pi-hole v6")
    #expect(capabilities == PiholeV6Service.capabilities)
  }

  @Test(arguments: [PiholeVersion.v5, .v6])
  func piholeServersUnblockDomainsAndServeTheAdminPage(version: PiholeVersion) {
    let capabilities = ServerConfig(url: "http://pi.hole", kind: .pihole(version)).capabilities
    #expect(capabilities.webPagePath == "/admin")
    #expect(capabilities.domainUnblock == .available)
  }

  @Test("v5 refresh error matches the capability reason")
  @MainActor
  func v5UnsupportedErrorMatchesCapabilityReason() async {
    let service = PiholeV5Service(
      baseURL: v5BaseURL,
      session: MockURLSession(),
      apiToken: "test-token"
    )
    await #expect(throws: ServerError.unsupported(PiholeV5Service.blocklistRefreshUnsupportedReason)) {
      try await service.refreshBlocklists()
    }
  }
}

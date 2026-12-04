import Foundation
import HoleberryCoreTestSupport
import Testing

@testable import HoleberryCore

@Suite("PiholeServiceFactory")
@MainActor
struct PiholeServiceFactoryTests {
  @Test("buildClient throws on an invalid URL instead of trapping")
  func buildClientThrowsOnBadURL() {
    #expect(URL(string: "") == nil)
    let config = ServerConfig(url: "", version: .v6)

    #expect(throws: PiholeError.invalidServerURL) {
      try ConcretePiholeClientFactory(authSessionFactory: MockAuthSessionFactory())
        .buildClient(config: config, credential: "x", session: MockURLSession())
    }
  }

  @Test("buildClient rejects relative and hostless URLs", arguments: ["/pihole", "pihole.local"])
  func buildClientRejectsURLsWithoutAValidHost(url: String) {
    let config = ServerConfig(url: url, version: .v6)

    #expect(throws: PiholeError.invalidServerURL) {
      try ConcretePiholeClientFactory(authSessionFactory: MockAuthSessionFactory())
        .buildClient(config: config, credential: "x", session: MockURLSession())
    }
  }
}

import Foundation
import Testing

@testable import HoleberryCore

@MainActor
@Suite("ClientBuilder")
struct ClientBuilderTests {
  @Test("A failed build invalidates the session it created")
  func failedBuildInvalidatesSession() {
    let config = ServerConfig(url: "http://test.local", version: .v6)
    let factory = MockPiholeServiceFactory()

    let clientSession = MockURLSession()
    let clientSessionFactory = MockURLSessionFactory()
    clientSessionFactory.makeSessionHandler = { clientSession }
    let clientBuilder = ClientBuilder(urlSessionFactory: clientSessionFactory)
    factory.buildClientError = PiholeError.unknown("x")

    #expect(throws: PiholeError.self) {
      try clientBuilder.buildClient(
        using: factory, config: config, credential: "x", trustedHosts: ["test.local"])
    }
    #expect(clientSession.invalidateAndCancelCallCount == 1)

    let serviceSession = MockURLSession()
    let serviceSessionFactory = MockURLSessionFactory()
    serviceSessionFactory.makeSessionHandler = { serviceSession }
    let serviceBuilder = ClientBuilder(urlSessionFactory: serviceSessionFactory)
    factory.buildServiceError = PiholeError.unknown("x")

    #expect(throws: PiholeError.self) {
      try serviceBuilder.buildService(
        using: factory, config: config, credential: "x", trustedHosts: ["test.local"])
    }
    #expect(serviceSession.invalidateAndCancelCallCount == 1)
  }

  @Test("A successful build keeps the session and passes the trusted hosts")
  func successfulBuildKeepsSessionAndTrust() throws {
    let config = ServerConfig(url: "http://a.local", version: .v6)
    let session = MockURLSession()
    let urlSessionFactory = MockURLSessionFactory()
    urlSessionFactory.makeSessionHandler = { session }
    let builder = ClientBuilder(urlSessionFactory: urlSessionFactory)
    let factory = MockPiholeServiceFactory()
    let trustedHosts: Set<String> = ["a.local", "b.local"]

    let client = try builder.buildClient(
      using: factory, config: config, credential: "x", trustedHosts: trustedHosts)

    #expect(client.id == config.id)
    #expect(factory.buildClientLastSession as? MockURLSession === session)
    #expect(session.invalidateAndCancelCallCount == 0)
    #expect(urlSessionFactory.lastTrustedHosts == trustedHosts)
    #expect(urlSessionFactory.lastConfiguration?.httpCookieStorage !== HTTPCookieStorage.shared)
  }
}

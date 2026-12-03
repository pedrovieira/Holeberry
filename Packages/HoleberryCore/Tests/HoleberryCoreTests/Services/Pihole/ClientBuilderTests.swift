import Foundation
import HoleberryCoreTestSupport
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
      try clientBuilder.buildClient(using: factory, config: config, credential: "x")
    }
    #expect(clientSession.invalidateAndCancelCallCount == 1)

    let serviceSession = MockURLSession()
    let serviceSessionFactory = MockURLSessionFactory()
    serviceSessionFactory.makeSessionHandler = { serviceSession }
    let serviceBuilder = ClientBuilder(urlSessionFactory: serviceSessionFactory)
    factory.buildServiceError = PiholeError.unknown("x")

    #expect(throws: PiholeError.self) {
      try serviceBuilder.buildService(using: factory, config: config, credential: "x")
    }
    #expect(serviceSession.invalidateAndCancelCallCount == 1)
  }

  @Test("A successful build keeps the session and trusts only the server's host")
  func successfulBuildKeepsSessionAndTrust() throws {
    let config = ServerConfig(url: "http://a.local", version: .v6)
    let session = MockURLSession()
    let urlSessionFactory = MockURLSessionFactory()
    urlSessionFactory.makeSessionHandler = { session }
    let builder = ClientBuilder(urlSessionFactory: urlSessionFactory)
    let factory = MockPiholeServiceFactory()

    let client = try builder.buildClient(using: factory, config: config, credential: "x")

    #expect(client.id == config.id)
    #expect(factory.buildClientLastSession as? MockURLSession === session)
    #expect(session.invalidateAndCancelCallCount == 0)
    #expect(urlSessionFactory.lastTrustedHosts == ["a.local"])
    #expect(urlSessionFactory.lastConfiguration?.httpCookieStorage !== HTTPCookieStorage.shared)
  }

  @Test("The trusted host omits the port and path")
  func trustedHostOmitsPortAndPath() throws {
    let config = ServerConfig(url: "https://pi.example:8443/admin", version: .v6)
    let urlSessionFactory = MockURLSessionFactory()
    let builder = ClientBuilder(urlSessionFactory: urlSessionFactory)
    let factory = MockPiholeServiceFactory()

    _ = try builder.buildClient(using: factory, config: config, credential: "x")
    #expect(urlSessionFactory.lastTrustedHosts == ["pi.example"])

    _ = try builder.buildService(using: factory, config: config, credential: "x")
    #expect(urlSessionFactory.lastTrustedHosts == ["pi.example"])
  }

  @Test("An invalid scheme trusts no hosts")
  func invalidSchemeTrustsNoHosts() {
    let config = ServerConfig(url: "ftp://host", version: .v6)
    let urlSessionFactory = MockURLSessionFactory()
    let builder = ClientBuilder(urlSessionFactory: urlSessionFactory)
    let factory = MockPiholeServiceFactory()

    _ = try? builder.buildClient(using: factory, config: config, credential: "x")

    #expect(urlSessionFactory.lastTrustedHosts == [])
  }
}

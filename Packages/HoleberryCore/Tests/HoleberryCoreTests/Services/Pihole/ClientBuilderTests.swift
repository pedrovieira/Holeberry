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
    let factory = MockDNSClientFactory()

    let clientSession = MockURLSession()
    let clientSessionFactory = MockURLSessionFactory()
    clientSessionFactory.makeSessionHandler = { clientSession }
    let clientBuilder = ClientBuilder(urlSessionFactory: clientSessionFactory)
    factory.buildClientError = ServerError.unknown("x")

    #expect(throws: ServerError.self) {
      try clientBuilder.buildClient(using: factory, config: config, credential: "x")
    }
    #expect(clientSession.invalidateAndCancelCallCount == 1)
  }

  @Test("A successful build keeps the session and targets only the server's host")
  func successfulBuildKeepsSessionAndHost() throws {
    let config = ServerConfig(url: "http://a.local", version: .v6)
    let session = MockURLSession()
    let urlSessionFactory = MockURLSessionFactory()
    urlSessionFactory.makeSessionHandler = { session }
    let builder = ClientBuilder(urlSessionFactory: urlSessionFactory)
    let factory = MockDNSClientFactory()

    let client = try builder.buildClient(using: factory, config: config, credential: "x")

    #expect(factory.buildClientLastConfig?.id == config.id)
    #expect(factory.buildClientLastSession as? MockURLSession === session)
    #expect(session.invalidateAndCancelCallCount == 0)
    #expect(urlSessionFactory.lastHost == "a.local")
    #expect(urlSessionFactory.lastPinnedCertificateSHA256 == nil)
    #expect(urlSessionFactory.lastConfiguration?.httpCookieStorage !== HTTPCookieStorage.shared)
  }

  @Test("The client session carries the server's certificate pin")
  func clientSessionCarriesPin() throws {
    let config = ServerConfig(
      url: "https://pi.example:8443/admin",
      version: .v6,
      trust: .pinned(sha256: "abcdef")
    )
    let urlSessionFactory = MockURLSessionFactory()
    let builder = ClientBuilder(urlSessionFactory: urlSessionFactory)
    let factory = MockDNSClientFactory()

    _ = try builder.buildClient(using: factory, config: config, credential: "x")

    #expect(urlSessionFactory.lastHost == "pi.example")
    #expect(urlSessionFactory.lastPinnedCertificateSHA256 == "abcdef")
  }

  @Test("The host omits the port and path")
  func hostOmitsPortAndPath() throws {
    let config = ServerConfig(url: "https://pi.example:8443/admin", version: .v6)
    let urlSessionFactory = MockURLSessionFactory()
    let builder = ClientBuilder(urlSessionFactory: urlSessionFactory)
    let factory = MockDNSClientFactory()

    _ = try builder.buildClient(using: factory, config: config, credential: "x")
    #expect(urlSessionFactory.lastHost == "pi.example")
  }

  @Test("The detection session carries the probe pin")
  func detectionSessionCarriesPin() {
    let urlSessionFactory = MockURLSessionFactory()
    let builder = ClientBuilder(urlSessionFactory: urlSessionFactory)

    _ = builder.makeDetectionSession(for: "https://pi.example/admin", pin: "abcdef")

    #expect(urlSessionFactory.lastHost == "pi.example")
    #expect(urlSessionFactory.lastPinnedCertificateSHA256 == "abcdef")
  }

  @Test("An invalid scheme targets no host")
  func invalidSchemeTargetsNoHost() {
    let config = ServerConfig(url: "ftp://host", version: .v6)
    let urlSessionFactory = MockURLSessionFactory()
    let builder = ClientBuilder(urlSessionFactory: urlSessionFactory)
    let factory = MockDNSClientFactory()

    _ = try? builder.buildClient(using: factory, config: config, credential: "x")

    #expect(urlSessionFactory.makeSessionCallCount == 1)
    #expect(urlSessionFactory.lastHost == nil)
  }
}

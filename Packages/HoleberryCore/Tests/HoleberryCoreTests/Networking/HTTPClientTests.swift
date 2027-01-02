import Foundation
import HoleberryCoreTestSupport
import Testing

@testable import HoleberryCore

@Suite("HTTPClient")
@MainActor
struct HTTPClientTests {
  private static let testURL = URL(string: "http://test.local/api")!

  private func makeResponse(code: Int) -> HTTPURLResponse {
    HTTPURLResponse(url: Self.testURL, statusCode: code, httpVersion: nil, headerFields: nil)!
  }

  @Test("Returns the body and status and sends the request unchanged")
  func successReturnsBodyAndStatus() async throws {
    let session = MockURLSession()
    let body = Data("hello".utf8)
    session.handlers = [{ _ in (body, self.makeResponse(code: 200)) }]

    var request = URLRequest(url: Self.testURL)
    request.httpMethod = "POST"
    request.timeoutInterval = 42

    let (data, response) = try await HTTPClient(session: session).send(request)

    #expect(data == body)
    #expect(response.statusCode == 200)
    let sent = try #require(session.requests.first)
    #expect(sent.url == request.url)
    #expect(sent.httpMethod == request.httpMethod)
    #expect(sent.timeoutInterval == 42)
  }

  @Test("Network failure maps to network")
  func networkFailureMapsToNetwork() async {
    let session = MockURLSession()
    let urlError = URLError(.notConnectedToInternet)
    session.handlers = [{ _ in throw urlError }]

    let request = URLRequest(url: Self.testURL)

    await #expect(throws: ServerError.network(urlError.localizedDescription)) {
      _ = try await HTTPClient(session: session).send(request)
    }
  }

  @Test("Untrusted certificate maps to tlsUntrusted")
  func untrustedCertificateMapsToTLSUntrusted() async {
    let session = MockURLSession()
    session.handlers = [{ _ in throw URLError(.serverCertificateUntrusted) }]

    let request = URLRequest(url: Self.testURL)

    await #expect(throws: ServerError.tlsUntrusted) {
      _ = try await HTTPClient(session: session).send(request)
    }
  }

  @Test("Non-HTTP reply throws unknown")
  func nonHTTPReplyThrowsUnknown() async {
    let plainResponse = URLResponse(
      url: Self.testURL,
      mimeType: nil,
      expectedContentLength: 0,
      textEncodingName: nil
    )
    let session = StubHTTPRequestable(data: Data(), response: plainResponse)

    let request = URLRequest(url: Self.testURL)

    await #expect(throws: ServerError.unknown("Invalid response")) {
      _ = try await HTTPClient(session: session).send(request)
    }
  }

  @Test("Non-2xx status is returned, not thrown", arguments: [400, 401, 404, 500])
  func nonSuccessStatusIsReturned(code: Int) async throws {
    let session = MockURLSession()
    let body = Data("error body".utf8)
    session.handlers = [{ _ in (body, self.makeResponse(code: code)) }]

    let request = URLRequest(url: Self.testURL)

    let (data, response) = try await HTTPClient(session: session).send(request)

    #expect(data == body)
    #expect(response.statusCode == code)
  }
}
